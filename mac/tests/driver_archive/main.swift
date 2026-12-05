import Foundation

var failures = 0
func arm(_ name: String, _ ok: Bool) { print((ok ? "  ok   " : "  FAIL ") + name); if !ok { failures += 1 } }

// the argument loop of a driver install.sh (3.2-nvk), plus an upstream-style flag
let script = """
while [ "$#" != 0 ]; do
  case "$1" in
    --payload)
      [ "$#" -ge 2 ] && [ -d "$2" ] || { echo "STOP" >&2; exit 2; }
      HERE=$(cd "$2" && pwd) || exit 2; shift 2;;
    --dlss=yes) DLSS_CHOICE=yes; shift;;
    --dlss=no) DLSS_CHOICE=no; shift;;
    --audio=yes) AUDIO_CHOICE=yes; shift;;
    --audio=no) AUDIO_CHOICE=no; shift;;
    --audio-only) AUDIO_ONLY=1; shift;;
    --webkit-fixup=manual|--webkit-fixup=auto|--webkit-fixup=skip) WEBKIT_CHOICE=${1#*=}; shift;;
    --efi-target)
      [ "$#" -ge 2 ] && [ -n "$2" ] || { echo "STOP" >&2; exit 2; }
      EFI_TARGET=$2; shift 2;;
    --x=*) shift;;
    *) echo "STOP: expected --payload directory, --dlss=yes|no" >&2; exit 2;;
  esac
done
"""
let o = DriverArchive.options(installScript: script)
arm("every option is found, in order, --payload and glob arms left out",
    o.map(\.name) == ["--dlss", "--audio", "--audio-only", "--webkit-fixup", "--efi-target"])
arm("yes/no and three-way choices keep their values", o.first { $0.name == "--dlss" }?.kind == .choice(["yes", "no"])
    && o.first { $0.name == "--webkit-fixup" }?.kind == .choice(["manual", "auto", "skip"]))
arm("an arm that reads $2 on its next lines takes a value", o.first { $0.name == "--efi-target" }?.kind == .value)
arm("an arm that reads nothing is a flag", o.first { $0.name == "--audio-only" }?.kind == .flag)

let a = DriverArchive.arguments(selection: ["--dlss": "yes", "--webkit-fixup": "auto", "--efi-target": "disk0s1", "--audio": ""], options: o)
arm("a valid selection becomes install.sh arguments in the installer's order",
    a == ["--dlss=yes", "--webkit-fixup=auto", "--efi-target", "disk0s1"])
arm("an EFI/OC path is one argument", DriverArchive.arguments(selection: ["--efi-target": "/Volumes/EFI/EFI/OC"], options: o) == ["--efi-target", "/Volumes/EFI/EFI/OC"])
arm("a flag is on or left out", DriverArchive.arguments(selection: ["--audio-only": "on"], options: o) == ["--audio-only"]
    && DriverArchive.arguments(selection: ["--audio-only": "yes"], options: o) == nil)
arm("an option the installer does not list is refused", DriverArchive.arguments(selection: ["--payload": "/tmp"], options: o) == nil
    && DriverArchive.arguments(selection: ["--rm-rf": "on"], options: o) == nil)
arm("a value the installer does not list is refused", DriverArchive.arguments(selection: ["--dlss": "maybe"], options: o) == nil)
arm("values with shell or option syntax are refused",
    ["-x", "disk0s1;rm", "$(id)", "a`b`", "../../etc", "", String(repeating: "a", count: 300)].allSatisfy {
        $0.isEmpty ? DriverArchive.arguments(selection: ["--efi-target": $0], options: o) == [] : DriverArchive.arguments(selection: ["--efi-target": $0], options: o) == nil })
arm("the version comes from either package name, else VERSION",
    DriverArchive.version(name: "nullmoth-nvidia-3.2.tar.gz", versionFile: nil) == "3.2"
    && DriverArchive.version(name: "nvidia-macos-driver-3.0.5-nvk.tar.gz", versionFile: nil) == "3.0.5"
    && DriverArchive.version(name: "nvidia-macos-driver-3.0.5-nvk-geekaudio2.tar.gz", versionFile: nil) == "3.0.5"
    && DriverArchive.version(name: "my-build.tar.gz", versionFile: "3.3\n") == "3.3"
    && DriverArchive.version(name: "my-build.tar.gz", versionFile: nil) == "")
if failures > 0 { exit(1) }
