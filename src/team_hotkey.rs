//! Team edition: system-wide hotkeys.
//!
//! - **Shift+Pause/Break**: Close all session windows and the main window.
//! - **Shift+ScrollLock**: Toggle minimize / restore all windows.
//! - **Shift+Home**: Decrease remote window opacity by 10%.
//! - **Shift+End**: Increase remote window opacity by 10%.
//! - **Ctrl+Alt+Home**: Bring remote sessions forward.
//! - **Ctrl+Shift+Home**: Bring the main window forward.
//!
//! Registered with Windows `RegisterHotKey`, so they fire whichever app is
//! active. They cannot fire on the Windows lock screen: that is a separate
//! secure desktop no normal app receives keys on.
//!
//! While a remote session window has focus, RustDesk's keyboard grab swallows
//! keys before Windows can turn them into a hotkey, so the grab calls
//! the corresponding trigger function itself (see `start_grab_loop` in
//! `keyboard.rs`).

use hbb_common::{config::LocalConfig, log};
use std::sync::Once;
use winapi::um::winuser::{
    GetMessageW, RegisterHotKey, SetTimer, UnregisterHotKey, MOD_ALT, MOD_CONTROL, MOD_NOREPEAT,
    MOD_SHIFT, MSG, VK_END, VK_HOME, VK_PAUSE, VK_SCROLL, WM_HOTKEY, WM_TIMER,
};

const HOTKEY_FORCE_CLOSE: i32 = 0x5443;
const HOTKEY_TOGGLE_MINIMIZE: i32 = 0x5444;
const HOTKEY_OPACITY_DOWN: i32 = 0x5445;
const HOTKEY_OPACITY_UP: i32 = 0x5446;
const HOTKEY_BRING_REMOTE: i32 = 0x5447;
const HOTKEY_BRING_MAIN: i32 = 0x5448;

const SHORTCUTS: [(i32, &str, &str); 6] = [
    (HOTKEY_FORCE_CLOSE, "team-hotkey-close", "shift:pause"),
    (
        HOTKEY_TOGGLE_MINIMIZE,
        "team-hotkey-minimize",
        "shift:scroll",
    ),
    (
        HOTKEY_OPACITY_DOWN,
        "team-hotkey-opacity-down",
        "shift:home",
    ),
    (HOTKEY_OPACITY_UP, "team-hotkey-opacity-up", "shift:end"),
    (
        HOTKEY_BRING_REMOTE,
        "team-hotkey-remote-front",
        "ctrl+alt:home",
    ),
    (
        HOTKEY_BRING_MAIN,
        "team-hotkey-main-front",
        "ctrl+shift:home",
    ),
];

fn parse_shortcut(value: &str) -> Option<(u32, u32)> {
    let (modifiers, key) = value.split_once(':')?;
    let mut mods = 0;
    for modifier in modifiers.split('+') {
        mods |= match modifier {
            "ctrl" => MOD_CONTROL,
            "alt" => MOD_ALT,
            "shift" => MOD_SHIFT,
            _ => return None,
        };
    }
    let key = match key {
        "pause" => VK_PAUSE,
        "scroll" => VK_SCROLL,
        "home" => VK_HOME,
        "end" => VK_END,
        _ => return None,
    };
    Some((mods as u32, key as u32))
}

fn configured_shortcuts() -> Vec<(i32, u32, u32)> {
    SHORTCUTS
        .iter()
        .filter_map(|(id, option, default)| {
            let value = LocalConfig::get_option(option);
            let value = if value.is_empty() { *default } else { &value };
            parse_shortcut(value).map(|(mods, key)| (*id, mods, key))
        })
        .collect()
}

fn dispatch(id: i32) {
    match id {
        HOTKEY_FORCE_CLOSE => trigger_force_close(),
        HOTKEY_TOGGLE_MINIMIZE => trigger_toggle_minimize(),
        HOTKEY_OPACITY_DOWN => trigger_opacity_down(),
        HOTKEY_OPACITY_UP => trigger_opacity_up(),
        HOTKEY_BRING_REMOTE => trigger_bring_remote_front(),
        HOTKEY_BRING_MAIN => trigger_bring_main_front(),
        _ => {}
    }
}

pub fn handle_grabbed(key: rdev::Key, shift: bool, ctrl: bool, alt: bool, press: bool) -> bool {
    let vk = match key {
        rdev::Key::Pause => VK_PAUSE,
        rdev::Key::ScrollLock => VK_SCROLL,
        rdev::Key::Home => VK_HOME,
        rdev::Key::End => VK_END,
        _ => return false,
    } as u32;
    let mods = (if shift { MOD_SHIFT } else { 0 })
        | (if ctrl { MOD_CONTROL } else { 0 })
        | (if alt { MOD_ALT } else { 0 });
    if let Some((id, _, _)) = configured_shortcuts()
        .into_iter()
        .find(|(_, expected, key)| *expected == mods as u32 && *key == vk)
    {
        if press {
            dispatch(id);
        }
        true
    } else {
        false
    }
}

pub fn start() {
    static START: Once = Once::new();
    START.call_once(|| {
        std::thread::spawn(|| unsafe {
            let mut hotkeys = Vec::new();
            SetTimer(std::ptr::null_mut(), 1, 1000, None);

            let mut msg: MSG = std::mem::zeroed();
            while GetMessageW(&mut msg, std::ptr::null_mut(), 0, 0) > 0 {
                if msg.message == WM_HOTKEY {
                    dispatch(msg.wParam as i32);
                } else if msg.message == WM_TIMER {
                    let updated = configured_shortcuts();
                    if hotkeys != updated {
                        for &(id, _, _) in &hotkeys {
                            UnregisterHotKey(std::ptr::null_mut(), id);
                        }
                        for &(id, mods, vk) in &updated {
                            if RegisterHotKey(
                                std::ptr::null_mut(),
                                id,
                                mods | MOD_NOREPEAT as u32,
                                vk,
                            ) == 0
                            {
                                log::warn!("Team hotkey {id} could not be registered");
                            }
                        }
                        hotkeys = updated;
                    }
                }
            }
        });
    });
}

pub fn trigger_force_close() {
    let _ = crate::flutter::push_global_event(
        crate::flutter::APP_TYPE_MAIN,
        r#"{"name":"force_close_all"}"#.to_owned(),
    );
}

pub fn trigger_toggle_minimize() {
    let _ = crate::flutter::push_global_event(
        crate::flutter::APP_TYPE_MAIN,
        r#"{"name":"toggle_minimize"}"#.to_owned(),
    );
}

pub fn trigger_opacity_down() {
    let _ = crate::flutter::push_global_event(
        crate::flutter::APP_TYPE_MAIN,
        r#"{"name":"opacity_down"}"#.to_owned(),
    );
}

pub fn trigger_opacity_up() {
    let _ = crate::flutter::push_global_event(
        crate::flutter::APP_TYPE_MAIN,
        r#"{"name":"opacity_up"}"#.to_owned(),
    );
}

pub fn trigger_bring_remote_front() {
    let _ = crate::flutter::push_global_event(
        crate::flutter::APP_TYPE_MAIN,
        r#"{"name":"bring_remote_front"}"#.to_owned(),
    );
}

pub fn trigger_bring_main_front() {
    let _ = crate::flutter::push_global_event(
        crate::flutter::APP_TYPE_MAIN,
        r#"{"name":"bring_main_front"}"#.to_owned(),
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn default_bindings_are_valid_and_distinct() {
        let bindings: Vec<_> = SHORTCUTS
            .iter()
            .map(|(_, _, default)| parse_shortcut(default).unwrap())
            .collect();
        for (i, binding) in bindings.iter().enumerate() {
            assert!(!bindings[..i].contains(binding));
        }
        assert_eq!(
            parse_shortcut("shift:pause"),
            Some((MOD_SHIFT as u32, VK_PAUSE as u32))
        );
    }

    #[test]
    fn invalid_shortcuts_are_rejected() {
        assert!(parse_shortcut("home").is_none());
        assert!(parse_shortcut("shift:unknown").is_none());
        assert!(parse_shortcut("meta:home").is_none());
    }
}
