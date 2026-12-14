import hashlib
import pathlib
import re
import subprocess
import tempfile

repo = pathlib.Path("/home/nostar/Documents/Default Project/rsutdesk")
bundle = repo / "flutter/build/linux/x64/release/bundle"
output = repo / "dist/rustdesk-team-1.5.1-zoom-ubuntu26.04-amd64.deb"
expected = "74890fa9bca61437a31fab003611b2b1f46d77f098521bcbb9d06af12c96285e"
assert hashlib.sha256((bundle / "lib/librustdesk.so").read_bytes()).hexdigest() == expected
with tempfile.TemporaryDirectory(prefix="rustdesk-deb-") as temporary:
    stage = pathlib.Path(temporary)
    subprocess.run(["dpkg-deb", "-R", str(repo / "dist/rustdesk-team-1.5.1.deb"), str(stage / "pkg")], check=True)
    package = stage / "pkg"
    subprocess.run(["cp", "-a", str(bundle) + "/.", str(package / "usr/share/rustdesk")], check=True)
    extension = pathlib.Path("/home/nostar/.local/share/gnome-shell/extensions/cursor-position@rustdesk-team")
    extension_dest = package / "usr/share/gnome-shell/extensions/cursor-position@rustdesk-team"
    extension_dest.mkdir(parents=True, exist_ok=True)
    subprocess.run(["cp", "-a", str(extension) + "/.", str(extension_dest)], check=True)
    extension_dest.chmod(0o755)
    for item in extension_dest.rglob("*"):
        item.chmod(0o755 if item.is_dir() else 0o644)
    rule_dest = package / "usr/lib/udev/rules.d"
    rule_dest.mkdir(parents=True, exist_ok=True)
    subprocess.run(["cp", "/home/nostar/99-rustdesk-vmware-mouse.rules", str(rule_dest)], check=True)
    (rule_dest / "99-rustdesk-vmware-mouse.rules").chmod(0o644)
    postinst = package / "DEBIAN/postinst"
    postinst_text = postinst.read_text()
    postinst_text = postinst_text.replace(
        "\tINITSYS=", "\tudevadm control --reload-rules || true\n\tINITSYS=", 1)
    postinst.write_text(postinst_text)
    postinst.chmod(0o755)
    control = package / "DEBIAN/control"
    text = control.read_text()
    (stage / "debian").mkdir()
    (stage / "debian/control").write_text("Source: rustdesk\n\n" + text)
    files = [bundle / "rustdesk"] + list((bundle / "lib").glob("*.so"))
    deps = subprocess.check_output(
        ["dpkg-shlibdeps", "-O", "--ignore-missing-info", "-l" + str(bundle / "lib")]
        + ["-e" + str(f) for f in files], cwd=stage, text=True
    ).strip().removeprefix("shlibs:Depends=")
    assert deps and "\n" not in deps
    old_deps = re.search(r"^Depends: (.*)$", text, re.M).group(1)
    text = re.sub(r"^Version: .*$", "Version: 1.5.1-2teamzoom", text, flags=re.M)
    text = re.sub(r"^Depends: .*$", "Depends: " + old_deps + ", " + deps, text, flags=re.M)
    control.write_text(text)
    checksums = []
    for file in sorted(package.rglob("*")):
        if file.is_file() and not file.is_symlink() and "DEBIAN" not in file.relative_to(package).parts:
            checksums.append(hashlib.md5(file.read_bytes()).hexdigest() + "  " + str(file.relative_to(package)))
    (package / "DEBIAN/md5sums").write_text("\n".join(checksums) + "\n")
    subprocess.run(["dpkg-deb", "--root-owner-group", "-b", str(package), str(output)], check=True)
checksum = hashlib.sha256(output.read_bytes()).hexdigest()
output.with_suffix(".deb.sha256").write_text(checksum + "  " + output.name + "\n")
print(output)
print(checksum)
