//! Team edition: remembered public keys of LAN desktops ("trust on first use", like SSH).
//!
//! There is no ID server to vouch for a desktop's key, so the controller remembers the key a
//! desktop shows on the first connection and expects the same key afterwards. Sessions are
//! encrypted either way; a changed key is held back until the user confirms it.

use hbb_common::{
    config::{self, Config},
    log,
    protobuf::{Message as _, UnknownValueRef},
    sodiumoxide::crypto::sign,
};
use serde_derive::{Deserialize, Serialize};
use std::{collections::HashMap, path::PathBuf, sync::Mutex};

use base::message_proto::{Hash, PublicKey};
use hbb_common::rendezvous_proto::IdPk;
use sha2::{Digest, Sha256};
use std::net::IpAddr;

/// Unknown-field number in the signed `IdPk` that carries the desktop's long-term signing key.
/// An unknown field keeps the shared protocol definition untouched; older builds ignore it.
pub const SIGN_PK_FIELD: u32 = 1001;
const PAIRING_PROOF_FIELD: u32 = 1002;
const PAIRING_CHALLENGE_FIELD: u32 = 1003;
pub type PairingKey = [u8; sign::PUBLICKEYBYTES];

pub fn advertise_pairing(challenge: &mut Hash) {
    challenge
        .mut_unknown_fields()
        .add_varint(PAIRING_CHALLENGE_FIELD, 1);
}

pub fn offers_pairing(challenge: &Hash) -> bool {
    matches!(
        challenge.unknown_fields().get(PAIRING_CHALLENGE_FIELD),
        Some(UnknownValueRef::Varint(1))
    )
}

pub fn local_pairing_fingerprint() -> Option<String> {
    let key: PairingKey = Config::get_key_pair().1.try_into().ok()?;
    Some(pairing_fingerprint(&key))
}

// Bind the controller's proof to this particular encrypted handshake. In particular,
// copying a proof onto another connection or replacing its encrypted session key fails.
fn pairing_transcript(host: &[u8], responder: &[u8], reply: &PublicKey) -> [u8; 32] {
    let mut hash = Sha256::new();
    hash.update(b"RustDesk Team LAN pairing v1\0");
    for part in [
        host,
        responder,
        reply.asymmetric_value.as_ref(),
        reply.symmetric_value.as_ref(),
    ] {
        hash.update((part.len() as u64).to_be_bytes());
        hash.update(part);
    }
    hash.update(reply.kx_version.to_be_bytes());
    hash.finalize().into()
}

pub fn attach_pairing_proof(reply: &mut PublicKey, host: &[u8], responder: &[u8]) {
    let (sk, pk) = Config::get_key_pair();
    let (Ok(sk), Ok(pk)): (Result<[u8; sign::SECRETKEYBYTES], _>, Result<PairingKey, _>) =
        (sk.try_into(), pk.try_into())
    else {
        return;
    };
    let mut proof = pk.to_vec();
    proof.extend_from_slice(&sign::sign(
        &pairing_transcript(host, responder, reply),
        &sign::SecretKey(sk),
    ));
    reply
        .mut_unknown_fields()
        .add_length_delimited(PAIRING_PROOF_FIELD, proof);
}

pub fn verify_pairing_proof(reply: &PublicKey, host: &[u8], responder: &[u8]) -> Option<PairingKey> {
    let Some(UnknownValueRef::LengthDelimited(proof)) =
        reply.unknown_fields().get(PAIRING_PROOF_FIELD)
    else {
        return None;
    };
    if proof.len() != sign::PUBLICKEYBYTES + sign::SIGNATUREBYTES + 32 {
        return None;
    }
    let (key, signed) = proof.split_at(sign::PUBLICKEYBYTES);
    let key: PairingKey = key.try_into().ok()?;
    let transcript = sign::verify(signed, &sign::PublicKey(key)).ok()?;
    (transcript == pairing_transcript(host, responder, reply)).then_some(key)
}

pub fn pairing_fingerprint(key: &PairingKey) -> String {
    Sha256::digest(key)[..8]
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

pub fn is_paired(ip: IpAddr, key: &PairingKey) -> bool {
    let _lock = LOCK.lock().unwrap();
    let paired: KnownKeys = config::load_path(Config::path("team_paired_devices.toml"));
    paired.keys.get(&ip.to_string()) == Some(&crate::encode64(key))
}

pub fn remember_pairing(ip: IpAddr, key: &PairingKey) -> hbb_common::ResultType<()> {
    let _lock = LOCK.lock().unwrap();
    let path = Config::path("team_paired_devices.toml");
    let mut paired: KnownKeys = config::load_path(path.clone());
    paired.keys.insert(ip.to_string(), crate::encode64(key));
    config::store_path(path, paired)?;
    Ok(())
}

#[derive(Debug, Default, Serialize, Deserialize)]
struct KnownKeys {
    #[serde(default)]
    keys: HashMap<String, String>,
}

lazy_static::lazy_static! {
    static ref LOCK: Mutex<()> = Mutex::new(());
    /// Keys that differed from the remembered one, waiting for the user's decision.
    static ref CHANGED: Mutex<HashMap<String, Vec<u8>>> = Default::default();
}

fn file() -> PathBuf {
    Config::path("team_known_keys.toml")
}

fn norm(peer: &str) -> String {
    peer.trim().to_lowercase()
}

/// Adds our long-term signing key to the `IdPk` the desktop signs during the handshake.
pub fn attach_sign_pk(id_pk: &mut IdPk, sign_pk: &[u8]) {
    id_pk
        .mut_unknown_fields()
        .add_length_delimited(SIGN_PK_FIELD, sign_pk.to_vec());
}

/// The signing key a desktop put inside its signed `IdPk`. Not yet verified: the caller checks
/// the signature with it, then compares it with the remembered key.
pub fn signed_sign_pk(signed: &[u8]) -> Option<[u8; sign::PUBLICKEYBYTES]> {
    if signed.len() <= sign::SIGNATUREBYTES {
        return None;
    }
    let id_pk = IdPk::parse_from_bytes(&signed[sign::SIGNATUREBYTES..]).ok()?;
    match id_pk.unknown_fields().get(SIGN_PK_FIELD) {
        Some(UnknownValueRef::LengthDelimited(b)) if b.len() == sign::PUBLICKEYBYTES => {
            let mut pk = [0u8; sign::PUBLICKEYBYTES];
            pk.copy_from_slice(b);
            Some(pk)
        }
        _ => None,
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum KeyCheck {
    /// First connection: the key is now remembered.
    New,
    Match,
    /// Differs from the remembered key; held until [`trust`] or the next connection.
    Changed,
}

pub fn check(peer: &str, sign_pk: &[u8]) -> KeyCheck {
    let peer = norm(peer);
    let encoded = crate::encode64(sign_pk);
    let _lock = LOCK.lock().unwrap();
    let mut known: KnownKeys = config::load_path(file());
    match known.keys.get(&peer) {
        Some(saved) if *saved == encoded => {
            CHANGED.lock().unwrap().remove(&peer);
            KeyCheck::Match
        }
        Some(_) => {
            log::warn!("LAN key of {} changed since the last connection", peer);
            CHANGED.lock().unwrap().insert(peer, sign_pk.to_vec());
            KeyCheck::Changed
        }
        None => {
            log::info!("Remembering LAN key of {}", peer);
            known.keys.insert(peer, encoded);
            if let Err(e) = config::store_path(file(), known) {
                log::error!("Failed to save LAN key: {}", e);
            }
            KeyCheck::New
        }
    }
}

lazy_static::lazy_static! {
    /// A session message read during the key exchange that belongs to the session itself.
    static ref PENDING_FIRST: Mutex<HashMap<String, Vec<u8>>> = Default::default();
}

/// Keeps a message the key exchange read but the session must still handle.
pub fn set_pending_first(peer: &str, bytes: Vec<u8>) {
    PENDING_FIRST.lock().unwrap().insert(norm(peer), bytes);
}

/// The message kept by [`set_pending_first`], if any. The session handles it before reading.
pub fn take_pending_first(peer: &str) -> Option<Vec<u8>> {
    PENDING_FIRST.lock().unwrap().remove(&norm(peer))
}

/// The changed key of `peer` waiting for the user's decision, if any.
pub fn take_changed(peer: &str) -> Option<Vec<u8>> {
    CHANGED.lock().unwrap().remove(&norm(peer))
}

/// Replaces the remembered key of `peer` after the user accepted it.
pub fn trust(peer: &str, sign_pk: &[u8]) {
    let peer = norm(peer);
    let _lock = LOCK.lock().unwrap();
    let mut known: KnownKeys = config::load_path(file());
    known.keys.insert(peer.clone(), crate::encode64(sign_pk));
    match config::store_path(file(), known) {
        Ok(()) => log::info!("Trusted new LAN key of {}", peer),
        Err(e) => log::error!("Failed to save LAN key: {}", e),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pairing_proof_cannot_be_replayed_or_rekeyed() {
        let (key, secret) = sign::gen_keypair();
        let host = [1; 32];
        let responder = [2; 32];
        let mut reply = PublicKey {
            asymmetric_value: vec![3; 32].into(),
            symmetric_value: vec![4; 48].into(),
            kx_version: 1,
            ..Default::default()
        };
        assert_eq!(verify_pairing_proof(&reply, &host, &responder), None);
        let mut proof = key.0.to_vec();
        proof.extend(sign::sign(&pairing_transcript(&host, &responder, &reply), &secret));
        reply.mut_unknown_fields().add_length_delimited(PAIRING_PROOF_FIELD, proof);
        assert_eq!(verify_pairing_proof(&reply, &host, &responder), Some(key.0));
        assert_eq!(verify_pairing_proof(&reply, &host, &[5; 32]), None);
        assert_eq!(verify_pairing_proof(&reply, &[5; 32], &responder), None);
        reply.symmetric_value = vec![5; 48].into();
        assert_eq!(verify_pairing_proof(&reply, &host, &responder), None);
    }

    #[test]
    fn sign_pk_round_trips_through_signed_id_pk() {
        let (pk, sk) = sign::gen_keypair();
        let mut id_pk = IdPk {
            id: "123".to_owned(),
            pk: vec![7u8; 32].into(),
            ..Default::default()
        };
        attach_sign_pk(&mut id_pk, &pk.0);
        let signed = sign::sign(&id_pk.write_to_bytes().unwrap(), &sk);
        assert_eq!(signed_sign_pk(&signed), Some(pk.0));
        // The signature still verifies, and the regular fields survive.
        let (id, box_pk, _, _) = crate::common::decode_id_pk_dtls(&signed, &pk).unwrap();
        assert_eq!(id, "123");
        assert_eq!(box_pk, [7u8; 32]);
    }

    #[test]
    fn missing_field_means_old_build() {
        let (_, sk) = sign::gen_keypair();
        let id_pk = IdPk {
            id: "123".to_owned(),
            pk: vec![7u8; 32].into(),
            ..Default::default()
        };
        let signed = sign::sign(&id_pk.write_to_bytes().unwrap(), &sk);
        assert_eq!(signed_sign_pk(&signed), None);
        assert_eq!(signed_sign_pk(&[0u8; 10]), None);
    }
}
