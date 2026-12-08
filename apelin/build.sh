#!/bin/sh
# 去开屏广告 —— Apelin 外部构建脚本（roothide 与 rootless）。
# 由 apelin_project_build 调用，产物只有一个 .deb 到 $APELIN_PACKAGE_DIR。
set -eu
: "${APELIN_PACKAGE_DIR:?run this through apelin_project_build}"
: "${APELIN_PROJECT_ROOT:?}" "${APELIN_BOOTSTRAP:?}" "${APELIN_ARCHITECTURE:?}"
: "${APELIN_BUILD_ID:?}" "${TMPDIR:?}"
: "${APELIN_PREFIX?}" # roothide 上为空
: "${APELIN_CONFIGURATION:?}"
stage="$(mktemp -d "${TMPDIR:?}stage.XXXXXX")"
trap 'rm -rf -- "${stage:?}"' EXIT

NAME=NoSplashAd
VERSION=1.0.0
PKG_ID=com.mingzi88066.nosplashad
PKG_NAME="去开屏广告"
AUTHOR="mingzi88066"

cd "${APELIN_PROJECT_ROOT:?}"

case "${APELIN_BOOTSTRAP:?}" in
  roothide) ARCHS="arm64e"; BOOTSTRAP_DEFINE=APELIN_BOOTSTRAP_ROOTHIDE=1 ;;
  rootless) ARCHS="arm64 arm64e"; BOOTSTRAP_DEFINE=APELIN_BOOTSTRAP_ROOTLESS=1 ;;
  *) echo "unknown bootstrap ${APELIN_BOOTSTRAP}" >&2; exit 1 ;;
esac

if [ "${APELIN_CONFIGURATION:?}" = "release" ]; then
  OPT_FLAGS="-O2 -g"
else
  OPT_FLAGS="-O0 -g"
fi

mkdir -p "${stage:?}/slices"
slices=""
for arch in $ARCHS; do
  clang -arch "$arch" -dynamiclib -fobjc-arc -fvisibility=hidden $OPT_FLAGS \
    -DAPELIN_PACKAGE_ID="\"$PKG_ID\"" \
    -DAPELIN_VERSION="\"$VERSION\"" \
    -DAPELIN_BUILD_ID="\"$APELIN_BUILD_ID\"" \
    -D"$BOOTSTRAP_DEFINE" \
    -ISupport/include -ISources \
    -framework Foundation -framework UIKit \
    Support/lib/libsubstrate.tbd \
    Sources/*.m \
    -o "${stage:?}/slices/$NAME.$arch"
  ldid -S "${stage:?}/slices/$NAME.$arch"
  slices="$slices ${stage:?}/slices/$NAME.$arch"
done

# shellcheck disable=SC2086
lipo -create $slices -output "${stage:?}/$NAME.dylib"

root="${stage:?}/pkg${APELIN_PREFIX}/Library/MobileSubstrate/DynamicLibraries"
mkdir -p "${root:?}"
cp "${stage:?}/$NAME.dylib" "${root:?}/$NAME.dylib"
cp Resources/NoSplashAd.plist "${root:?}/$NAME.plist"

mkdir -p "${stage:?}/pkg/DEBIAN"
cat > "${stage:?}/pkg/DEBIAN/control" <<EOF
Package: $PKG_ID
Version: $VERSION
Architecture: ${APELIN_ARCHITECTURE:?}
Section: Tweaks
Priority: optional
Depends: mobilesubstrate
Name: $PKG_NAME
Author: $AUTHOR
Maintainer: $AUTHOR
Description: 拦截中国移动广东、驾校一点通、Xlife、携程旅行、一起作业、钉钉六个 App 的开屏启动广告。
EOF

dpkg-deb -b --root-owner-group "${stage:?}/pkg" "${APELIN_PACKAGE_DIR:?}/" >/dev/null
ls -1 "${APELIN_PACKAGE_DIR:?}"
