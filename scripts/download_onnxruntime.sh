#!/usr/bin/env bash
#
# Fetch the prebuilt onnxruntime.xcframework used by the MiniCPM-V iOS OCR
# layout detector (PP-DocLayoutV3). The repository does not track this binary.
#
# Why the source changed:
#   https://download.onnxruntime.ai/pod-archive-onnxruntime-c-1.21.0.zip
#   now serves a *.azureedge.net certificate (curl error 60) and returns 404
#   with cert checks disabled. See microsoft/onnxruntime#34408.
#   The same 1.21.0 iOS xcframework is published by Microsoft in the official
#   NuGet package Microsoft.ML.OnnxRuntime:
#     https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/1.21.0/microsoft.ml.onnxruntime.1.21.0.nupkg
#     inner path: runtimes/ios/native/onnxruntime.xcframework.zip
#
# Structural difference from the old CocoaPods archive:
#   old slices: ios-arm64, ios-arm64_x86_64-simulator, macos-arm64_x86_64
#   new slices: ios-arm64, ios-arm64_x86_64-simulator, ios-arm64_x86_64-maccatalyst
#   No macOS slice, and headers now live inside each .framework bundle
#   instead of a top-level Headers/. This project only uses the two iOS
#   slices, so the swap is safe.
#
# Usage:
#   ./scripts/download_onnxruntime.sh
#   FORCE=1 ./scripts/download_onnxruntime.sh
#   ORT_NUPKG_CACHE=/tmp/ort121.nupkg ./scripts/download_onnxruntime.sh
#
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "error: this script uses macOS ditto(1) to preserve xcframework symlinks" >&2
    exit 1
fi

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
DEST_DIR="${REPO_ROOT}/MiniCPM-V-demo/thirdparty"
DEST="${DEST_DIR}/onnxruntime.xcframework"

ORT_VERSION="1.21.0"
ORT_URL="https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/1.21.0/microsoft.ml.onnxruntime.1.21.0.nupkg"
ORT_NUPKG_SHA256="359b4782cfa2e288e6c4bbb9da1c231b085fb8e0d149faf8c3c843f54576559b"
INNER_ZIP_PATH="runtimes/ios/native/onnxruntime.xcframework.zip"
ORT_XCFRAMEWORK_SHA256="4a1e86cba16cd198ab7a2c3c23671d2304d027009f9300bdff29c6ae192943fd"

IOS_MIN_OS_VERSION="16.6"

: "${FORCE:=0}"

installed_version() {
    local plist="${DEST}/ios-arm64/onnxruntime.framework/Info.plist"
    [[ -f "${plist}" ]] || return 1
    plutil -extract CFBundleShortVersionString raw "${plist}" 2>/dev/null || return 1
}

patch_plist() {
    local plist="$1" platform="$2" sdk="$3"
    [[ -f "${plist}" ]] || return 0
    for pair in \
        "CFBundleDevelopmentRegion:string:en" \
        "CFBundleInfoDictionaryVersion:string:6.0" \
        "MinimumOSVersion:string:${IOS_MIN_OS_VERSION}" \
        "DTPlatformName:string:${platform}" \
        "DTSDKName:string:${sdk}"; do
        local key="${pair%%:*}" rest="${pair#*:}"
        local type="${rest%%:*}" value="${rest#*:}"
        plutil -remove "${key}" "${plist}" >/dev/null 2>&1 || true
        plutil -insert "${key}" "-${type}" "${value}" "${plist}"
    done
    plutil -remove CFBundleSupportedPlatforms "${plist}" >/dev/null 2>&1 || true
    if [[ "${platform}" == "iphoneos" ]]; then
        plutil -insert CFBundleSupportedPlatforms -json '["iPhoneOS"]' "${plist}"
    else
        plutil -insert CFBundleSupportedPlatforms -json '["iPhoneSimulator"]' "${plist}"
    fi
    plutil -remove UIDeviceFamily "${plist}" >/dev/null 2>&1 || true
    plutil -insert UIDeviceFamily -json '[1,2]' "${plist}"
}

patch_all_slices() {
    patch_plist "${DEST}/ios-arm64/onnxruntime.framework/Info.plist" \
        "iphoneos" "iphoneos"
    patch_plist "${DEST}/ios-arm64_x86_64-simulator/onnxruntime.framework/Info.plist" \
        "iphonesimulator" "iphonesimulator"
}

if [[ "${FORCE}" != "1" && -d "${DEST}" ]]; then
    local_ver="$(installed_version || true)"
    if [[ "${local_ver}" == "${ORT_VERSION}" ]]; then
        echo "onnxruntime.xcframework ${ORT_VERSION} already at ${DEST}"
        patch_all_slices
        echo "re-run with FORCE=1 to replace it"
        exit 0
    fi
    echo "found existing ${DEST} (version ${local_ver:-unknown}); replacing with ${ORT_VERSION}"
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/ort-xcframework.XXXXXX")"
cleanup() { rm -rf "${WORK}"; }
trap cleanup EXIT

NUPKG="${WORK}/ort.nupkg"
if [[ -n "${ORT_NUPKG_CACHE:-}" && -f "${ORT_NUPKG_CACHE}" ]]; then
    echo "using local cache ${ORT_NUPKG_CACHE}"
    cp "${ORT_NUPKG_CACHE}" "${NUPKG}"
else
    echo "downloading ${ORT_URL}"
    curl -fL --retry 3 --retry-delay 2 -o "${NUPKG}" "${ORT_URL}"
fi

actual_nupkg="$(shasum -a 256 "${NUPKG}" | awk '{print $1}')"
if [[ "${actual_nupkg}" != "${ORT_NUPKG_SHA256}" ]]; then
    echo "error: nupkg sha256 mismatch" >&2
    echo "  expected ${ORT_NUPKG_SHA256}" >&2
    echo "  actual   ${actual_nupkg}" >&2
    exit 1
fi

echo "extracting ${INNER_ZIP_PATH}"
unzip -q "${NUPKG}" "${INNER_ZIP_PATH}" -d "${WORK}/nuget"
INNER_ZIP="${WORK}/nuget/${INNER_ZIP_PATH}"

actual_xcf="$(shasum -a 256 "${INNER_ZIP}" | awk '{print $1}')"
if [[ "${actual_xcf}" != "${ORT_XCFRAMEWORK_SHA256}" ]]; then
    echo "error: xcframework zip sha256 mismatch" >&2
    echo "  expected ${ORT_XCFRAMEWORK_SHA256}" >&2
    echo "  actual   ${actual_xcf}" >&2
    exit 1
fi

ditto -x -k "${INNER_ZIP}" "${WORK}/unpacked"
SRC="${WORK}/unpacked/onnxruntime.xcframework"
if [[ ! -d "${SRC}" ]]; then
    echo "error: archive did not contain onnxruntime.xcframework" >&2
    exit 1
fi
for slice in ios-arm64 ios-arm64_x86_64-simulator; do
    if [[ ! -d "${SRC}/${slice}/onnxruntime.framework" ]]; then
        echo "error: missing required slice ${slice}" >&2
        exit 1
    fi
done

mkdir -p "${DEST_DIR}"
rm -rf "${DEST}"
ditto "${SRC}" "${DEST}"

patch_all_slices

echo "installed onnxruntime.xcframework ${ORT_VERSION} at ${DEST}"

# Verification summary: fail loudly if anything essential is missing.
final_ver="$(installed_version)"
min_os="$(plutil -extract MinimumOSVersion raw "${DEST}/ios-arm64/onnxruntime.framework/Info.plist")"
header_count="$(find "${DEST}/ios-arm64/onnxruntime.framework/Headers" -maxdepth 1 -name '*.h' | wc -l | tr -d ' ')"
echo "verified:"
echo "  version          : ${final_ver}"
echo "  MinimumOSVersion : ${min_os}"
echo "  headers          : ${header_count}"
echo "  slices           : $(ls "${DEST}" | tr '\n' ' ')"
