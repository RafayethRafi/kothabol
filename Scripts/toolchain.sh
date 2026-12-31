# Sourced by the other scripts. Sets swift_flags, the extra arguments for `swift build`, `swift test` and `swift run`,
# and swiftc_flags, the same for a direct `swiftc`.
#
# Command Line Tools that were updated in place can keep files of an older version, and then nothing compiles:
#  - PackageDescription.swiftmodule/*.private.swiftinterface: "Undefined symbols ... PackageDescription.Package"
#  - usr/include/swift/module.modulemap next to bridging.modulemap: "redefinition of module 'SwiftBridging'"
# The files belong to the system, so they stay; the build uses corrected copies in .build/toolchain instead.
swift_flags=()
swiftc_flags=()
_tools="$(xcode-select -p)"
_fixed="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)/.build/toolchain"
_pm="$_tools/usr/lib/swift/pm"
_api="$_pm/ManifestAPI/PackageDescription.swiftmodule"
_stale=0
for _file in "$_api"/*.private.swiftinterface; do
  # one that belongs to this version is as new as the public one next to it
  if [ -e "$_file" ] && [ "${_file%.private.swiftinterface}.swiftinterface" -nt "$_file" ] &&
    [ "$(head -3 "$_file" | grep compiler-version)" != "$(head -3 "${_file%.private.swiftinterface}.swiftinterface" | grep compiler-version)" ]; then _stale=1; fi
done
if [ "$_stale" = 1 ]; then
  if [ ! -e "$_fixed/pm/done" ]; then
    rm -rf "$_fixed/pm"
    mkdir -p "$_fixed/pm"
    cp -R "$_pm/ManifestAPI" "$_pm/PluginAPI" "$_fixed/pm/"
    find "$_fixed/pm" -name '*.private.swiftinterface' -delete
    touch "$_fixed/pm/done"
  fi
  export SWIFTPM_CUSTOM_LIBS_DIR="$_fixed/pm"
fi
_maps="$_tools/usr/include/swift"
if [ -e "$_maps/module.modulemap" ] && [ -e "$_maps/bridging.modulemap" ]; then
  mkdir -p "$_fixed"
  : >"$_fixed/empty.modulemap"
  cat >"$_fixed/overlay.yaml" <<YAML
{"version": 0, "case-sensitive": "false", "roots": [
  {"name": "$_maps/module.modulemap", "type": "file", "external-contents": "$_fixed/empty.modulemap"}]}
YAML
  swift_flags+=(-Xswiftc -vfsoverlay -Xswiftc "$_fixed/overlay.yaml" -Xcc -ivfsoverlay -Xcc "$_fixed/overlay.yaml")
  swiftc_flags+=(-vfsoverlay "$_fixed/overlay.yaml")
fi
unset _tools _fixed _pm _api _maps _file _stale
