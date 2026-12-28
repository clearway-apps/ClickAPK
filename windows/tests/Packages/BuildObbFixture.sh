#!/usr/bin/env bash
# Regenerate a standalone XAPK probe with two different expansion revisions.
# Requires a JDK, Android build-tools on PATH, Python 3 and the Android SDK.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p obj Fixtures
out="$PWD/Fixtures"
source_dir="$PWD/ObbFixture"
work="$(mktemp -d "$PWD/obj/obb-XXXXXX")"
trap 'rm -rf "$work"' EXIT
cd "$work"
jar="${ANDROID_JAR:-$ANDROID_HOME/platforms/android-36.1/android.jar}"
mkdir classes
javac -encoding UTF-8 --release 8 -classpath "$jar" -d classes "$source_dir/MainActivity.java"
d8 --lib "$jar" --min-api 26 --output . classes/dev/clickapk/obbfixture/*.class
aapt2 link -I "$jar" --manifest "$source_dir/AndroidManifest.xml" -o base.apk
zip -q base.apk classes.dex
keytool -genkeypair -keystore test.jks -alias fixture -keyalg RSA -storepass sample -keypass sample -dname CN=Fixture -validity 3650
apksigner sign --ks test.jks --ks-key-alias fixture --ks-pass pass:sample --key-pass pass:sample --v4-signing-enabled false base.apk
apksigner verify base.apk
python3 - "$out/fixture.xapk" <<'PYTHON'
import json, sys, zipfile
pkg = 'dev.clickapk.obbfixture'
manifest = dict(xapk_version=2, package_name=pkg, name='ClickAPK OBB Test', version_code='42',
                version_name='4.2', expansions=[], split_apks=[dict(id='base', file='base.apk')])
with zipfile.ZipFile(sys.argv[1], 'w', compression=zipfile.ZIP_DEFLATED) as archive:
    archive.write('base.apk')
    for kind, version, repeats in [('main', 37, 131072), ('patch', 42, 4096)]:
        name = f'{kind}.{version}.{pkg}.obb'
        archive.writestr(name, f'ClickAPK {kind}\n'.encode() * repeats)
        manifest['expansions'].append(dict(file=name, install_location='EXTERNAL_STORAGE',
            install_path=f'Android/obb/{pkg}/{name}'))
    archive.writestr('manifest.json', json.dumps(manifest))
PYTHON
