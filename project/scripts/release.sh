#!/bin/bash
set -euo pipefail

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
repository=SpokeSmile/weekledger
repository_url="https://github.com/$repository"
keychain_account=weekledger
sparkle_version=2.10.1
sparkle_sha256=4c2e48a3e50ebcc2c88a58a4c7264a1a99c3c31857ce754357afb9cdb323022a
output="$root/.build/releases"
sparkle_archive="$root/.build/Sparkle-$sparkle_version.zip"
bundle_id=local.kreditka.budget
minimum_macos=14.0

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

usage() {
    printf '%s\n' \
        'Первый запуск  bash scripts/release.sh init-key' \
        'Сборка         bash scripts/release.sh prepare 0.3.0 3' \
        'Подпись ZIP    bash scripts/release.sh sign 0.3.0' \
        'Публикация     bash scripts/release.sh publish 0.3.0'
}

resolve_sparkle() {
    if [[ ! -f "$sparkle_archive" ]]; then
        mkdir -p "$root/.build"
        curl --fail --silent --show-error --location \
            --output "$staging/Sparkle.zip" \
            "https://github.com/sparkle-project/Sparkle/releases/download/$sparkle_version/Sparkle-for-Swift-Package-Manager.zip"
        printf '%s  %s\n' "$sparkle_sha256" "$staging/Sparkle.zip" | shasum -a 256 -c -
        mv "$staging/Sparkle.zip" "$sparkle_archive"
    fi
    printf '%s  %s\n' "$sparkle_sha256" "$sparkle_archive" | shasum -a 256 -c -
    unzip -q "$sparkle_archive" -d "$staging/Sparkle"
    for tool in generate_keys sign_update; do
        [[ -x "$sparkle_bin/$tool" ]] || fail "В пакете Sparkle не найден $tool."
    done
    codesign --verify --deep --strict "$framework_dir/Sparkle.framework"
}

build_app() {
    local app=$1
    local entitlements=$2
    local info="$app/Contents/Info.plist"
    local sdk

    mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$root/.build/SwiftModuleCache"
    ditto "$framework_dir/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
    sdk=$(xcrun --sdk macosx --show-sdk-path)
    xcrun --sdk macosx swiftc -sdk "$sdk" -target "arm64-apple-macos$minimum_macos" \
        -swift-version 5 -O -module-cache-path "$root/.build/SwiftModuleCache" \
        -F "$framework_dir" -framework Sparkle -Xlinker -rpath -Xlinker '@executable_path/../Frameworks' \
        -o "$app/Contents/MacOS/Kreditka" "$root"/Kreditka/*.swift

    python3 - "$root/Kreditka" "$info" "$entitlements" "$bundle_id" \
        "$version" "$build" "$minimum_macos" "$public_key" <<'PY'
import plistlib
from pathlib import Path
import re
import sys

source, info, entitlements, identifier, version, build, minimum, public_key = sys.argv[1:]
values = {
    "DEVELOPMENT_LANGUAGE": "ru",
    "EXECUTABLE_NAME": "Kreditka",
    "PRODUCT_NAME": "Kreditka",
    "PRODUCT_BUNDLE_IDENTIFIER": identifier,
    "MARKETING_VERSION": version,
    "CURRENT_PROJECT_VERSION": build,
    "MACOSX_DEPLOYMENT_TARGET": minimum,
    "SPARKLE_PUBLIC_KEY": public_key,
}

def expand(value):
    if isinstance(value, str):
        return re.sub(r"\$\((\w+)\)", lambda match: values[match[1]], value)
    if isinstance(value, dict):
        return {key: expand(item) for key, item in value.items()}
    if isinstance(value, list):
        return [expand(item) for item in value]
    return value

for template, destination in (("Info.plist", info), ("Kreditka.entitlements", entitlements)):
    document = plistlib.loads((Path(source) / template).read_bytes())
    Path(destination).write_bytes(plistlib.dumps(expand(document)))
PY
    codesign --force --sign - --entitlements "$entitlements" "$app"
}

write_appcast() {
    local archive_path=$1
    local feed=$2
    local signature
    signature=$("$sparkle_bin/sign_update" --account "$keychain_account" -p "$archive_path")

    python3 - "$feed" "$archive_path" "$download_prefix$archive" "$repository_url/releases/tag/$tag" \
        "$version" "$build" "$minimum_macos" "$signature" <<'PY'
from datetime import datetime, timezone
from email.utils import format_datetime
from pathlib import Path
from xml.etree import ElementTree as xml
import sys

feed, archive, url, release, version, build, minimum, signature = sys.argv[1:]
namespace = "http://www.andymatuschak.org/xml-namespaces/sparkle"
xml.register_namespace("sparkle", namespace)

rss = xml.Element("rss", {"version": "2.0"})
channel = xml.SubElement(rss, "channel")
xml.SubElement(channel, "title").text = "Weekledger"
xml.SubElement(channel, "link").text = release
item = xml.SubElement(channel, "item")
xml.SubElement(item, "title").text = f"Weekledger {version}"
xml.SubElement(item, "link").text = release
xml.SubElement(item, "pubDate").text = format_datetime(datetime.now(timezone.utc))
for name, value in {
    "version": build,
    "shortVersionString": version,
    "minimumSystemVersion": f"{minimum}.0",
    "hardwareRequirements": "arm64",
}.items():
    xml.SubElement(item, f"{{{namespace}}}{name}").text = value
xml.SubElement(item, "enclosure", {
    "url": url,
    "type": "application/octet-stream",
    "length": str(Path(archive).stat().st_size),
    f"{{{namespace}}}edSignature": signature,
})
xml.ElementTree(rss).write(feed, encoding="utf-8", xml_declaration=True)
PY
    "$sparkle_bin/sign_update" --account "$keychain_account" "$feed"
}

verify_update() {
    local archive_path=$1
    local feed=$2
    local signature archive_url
    [[ -s "$archive_path" && -s "$feed" ]] ||
        fail "Для выпуска нужны appcast.xml и $archive."
    archive_url=$(xmllint --xpath 'string(/rss/channel/item/enclosure/@url)' "$feed")
    [[ "$archive_url" == "$download_prefix$archive" ]] ||
        fail "В appcast.xml указан неверный адрес скачивания."
    signature=$(xmllint --xpath 'string(/rss/channel/item/enclosure/@*[local-name()="edSignature"])' \
        "$feed")
    [[ -n "$signature" ]] || fail "В appcast.xml отсутствует подпись архива."
    "$sparkle_bin/sign_update" --account "$keychain_account" --verify "$feed"
    "$sparkle_bin/sign_update" --account "$keychain_account" --verify "$archive_path" "$signature"
}

sign_release() {
    local archive_path="$release/$archive"
    local feed="$staging/appcast.xml"
    local app="$staging/sign-check/Kreditka.app"
    local info="$app/Contents/Info.plist"

    [[ -s "$archive_path" ]] || fail "Сначала подготовь ZIP для $tag."
    ditto -x -k "$archive_path" "$staging/sign-check"
    codesign --verify --deep --strict "$app"
    [[ "$(plutil -extract CFBundleIdentifier raw "$info")" == "$bundle_id" &&
       "$(plutil -extract CFBundleShortVersionString raw "$info")" == "$version" &&
       "$(plutil -extract SUPublicEDKey raw "$info")" == "$public_key" &&
       "$(plutil -extract SUFeedURL raw "$info")" == "$repository_url/releases/latest/download/appcast.xml" ]] ||
        fail "Параметры архива не совпадают с версией, адресом ленты или ключом."
    build=$(plutil -extract CFBundleVersion raw "$info")
    write_appcast "$archive_path" "$feed"
    verify_update "$archive_path" "$feed"
    mv -f "$feed" "$release/appcast.xml"
    printf 'Готово к публикации: %s\n' "$release"
}

action=${1:-help}
case "$action" in
    help|-h|--help) usage; exit 0 ;;
    init-key) [[ $# == 1 ]] || { usage; exit 2; } ;;
    prepare) [[ $# == 3 ]] || { usage; exit 2; } ;;
    assemble) [[ $# == 3 ]] || { usage; exit 2; } ;;
    sign|publish) [[ $# == 2 ]] || { usage; exit 2; } ;;
    *) usage; exit 2 ;;
esac
[[ "$(uname -s)" == Darwin ]] || fail "Сборка и подпись требуют macOS с Xcode."

# Documents может синхронизироваться в iCloud, который добавляет метаданные к .app.
# До упаковки сохраняем подписываемые файлы в локальной временной папке.
staging=$(mktemp -d /tmp/weekledger-release.XXXXXX)
trap 'rm -rf -- "$staging"' EXIT
sparkle_bin="$staging/Sparkle/bin"
framework_dir="$staging/Sparkle/Sparkle.xcframework/macos-arm64_x86_64"

if [[ "$action" == init-key ]]; then
    resolve_sparkle
    "$sparkle_bin/generate_keys" --account "$keychain_account"
    exit 0
fi

version=$2
[[ "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] ||
    fail "Укажи версию в формате 0.3.0."
tag="v$version"
archive="Weekledger-$version-macOS-arm64.zip"
download_prefix="$repository_url/releases/download/$tag/"
release="$output/$tag"

if [[ "$action" == publish ]]; then
    command -v gh >/dev/null || fail "Для публикации через терминал установи GitHub CLI."
    gh auth status --hostname github.com
    resolve_sparkle
    verify_update "$release/$archive" "$release/appcast.xml"
    gh release create "$tag" \
        "$release/$archive" "$release/appcast.xml" \
        --repo "$repository" --title "Weekledger $version" --latest \
        --notes "Обновление приложения для macOS на Apple Silicon."
    exit 0
fi

resolve_sparkle
public_key=$("$sparkle_bin/generate_keys" --account "$keychain_account" -p) ||
    fail "Ключ подписи недоступен. Для первого релиза запусти init-key."
[[ "$public_key" =~ ^[A-Za-z0-9+/]{43}=$ ]] ||
    fail "Sparkle вернул некорректный публичный ключ."

if [[ "$action" == sign ]]; then
    sign_release
    exit 0
fi

build=$3
[[ "$build" =~ ^[1-9][0-9]{0,8}$ ]] && (( build > 2 )) ||
    fail "Номер сборки должен быть целым числом больше 2."
[[ ! -e "$release" ]] || fail "Пакет $tag уже подготовлен в $release."

mkdir -p "$output"

app="$staging/build/Kreditka.app"
build_app "$app" "$staging/Entitlements.plist"
info="$app/Contents/Info.plist"
framework="$app/Contents/Frameworks/Sparkle.framework"
[[ -d "$framework/XPCServices/Installer.xpc" ]] ||
    fail "В приложении отсутствует служба установки Sparkle."
[[ "$(plutil -extract CFBundleIdentifier raw "$info")" == "$bundle_id" &&
   "$(plutil -extract CFBundleVersion raw "$info")" == "$build" &&
   "$(plutil -extract SUPublicEDKey raw "$info")" == "$public_key" &&
   "$(plutil -extract SUFeedURL raw "$info")" == "$repository_url/releases/latest/download/appcast.xml" ]] ||
   fail "Настройки в собранном приложении не совпадают с параметрами выпуска."
codesign --verify --deep --strict "$app"

mkdir "$staging/assets"
ditto -c -k --sequesterRsrc --keepParent "$app" "$staging/assets/$archive"
mv "$staging/assets" "$release"
printf 'ZIP собран: %s/%s\n' "$release" "$archive"
if [[ "$action" == prepare ]]; then
    sign_release
fi
