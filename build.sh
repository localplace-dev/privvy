#!/usr/bin/env bash
# Builds privvy.
#
#   ./build.sh test              run the tests
#   ./build.sh run [url]         build for this Mac and open a window
#   ./build.sh dist v0.1.0       release files for Mac and Windows into dist/
#
# Mac builds need a Mac (they use Apple's WebKit through cgo).
# Windows builds cross-compile from anywhere (pure Go).
set -euo pipefail
cd "$(dirname "$0")"

mac_bin() { # arch out version
  local arch=$1 out=$2 ver=$3 carch=$1
  [ "$arch" = amd64 ] && carch=x86_64
  CGO_ENABLED=1 GOOS=darwin GOARCH=$arch CC="clang -arch $carch" \
    go build -trimpath -ldflags "-s -w -X main.version=$ver" -o "$out" .
}

mac_app() { # universal-binary version
  local bin=$1 ver=$2 app=dist/privvy.app
  rm -rf "$app" && mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  cp "$bin" "$app/Contents/MacOS/privvy"
  local set; set=$(mktemp -d)/AppIcon.iconset; mkdir -p "$set"
  for s in 16 32 128 256 512; do
    sips -z $s $s assets/app-icon-1024.png --out "$set/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) assets/app-icon-1024.png --out "$set/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$set" -o "$app/Contents/Resources/AppIcon.icns"
  cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>privvy</string>
  <key>CFBundleDisplayName</key><string>privvy</string>
  <key>CFBundleIdentifier</key><string>app.privvy.browser</string>
  <key>CFBundleExecutable</key><string>privvy</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${ver#v}</string>
  <key>CFBundleVersion</key><string>${ver#v}</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
</dict></plist>
PLIST
  codesign --force --deep -s - "$app" 2>/dev/null || true   # ad-hoc; real signing at release
}

case "${1:-test}" in
  test)
    go vet ./...
    GOOS=windows go vet ./...
    go test ./...
    ;;
  run)
    shift || true
    go build -o privvy . && ./privvy "$@"
    ;;
  dist)
    ver="${2:?usage: ./build.sh dist v0.1.0}"
    go test ./...
    rm -rf dist && mkdir -p dist
    if [ "$(uname)" = Darwin ]; then
      mac_bin arm64 dist/privvy-macos-arm64 "$ver"
      mac_bin amd64 dist/privvy-macos-amd64 "$ver"
      lipo -create -output dist/privvy-macos dist/privvy-macos-arm64 dist/privvy-macos-amd64
      mac_app dist/privvy-macos "$ver"
      (cd dist && ditto -c -k --keepParent privvy.app privvy-macos.zip)
    else
      echo "Not on a Mac: skipping macOS builds."
    fi
    # Icon, version info and manifest baked into the .exe (rsrc_windows_*.syso).
    v="${ver#v}"; v="${v%%-*}"
    go run github.com/tc-hib/go-winres@v0.3.3 simply --arch amd64,arm64 --manifest gui \
      --icon assets/app-icon-1024.png --product-name privvy --file-description "privvy private browser" \
      --product-version "$v.0" --file-version "$v.0" --original-filename privvy.exe \
      --copyright "Copyright (c) 2026 Bryan Camilo, MIT"
    for arch in amd64 arm64; do
      GOOS=windows GOARCH=$arch go build -trimpath -ldflags "-s -w -H windowsgui -X main.version=$ver" \
        -o "dist/privvy-windows-$arch.exe" .
    done
    (cd dist && shasum -a 256 privvy-macos privvy-macos.zip privvy-windows-*.exe 2>/dev/null > SHA256SUMS.txt || true)
    ls -la dist
    ;;
  *) echo "usage: ./build.sh test | run [url] | dist <version>"; exit 2 ;;
esac
