#!/usr/bin/env bash
# Regenerate the small binary test inputs. Requires JDK, Android SDK + NDK, zip/unzip
# and bundletool on the class path. Uses a temporary signing key, never a user's key.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p obj Fixtures
out="$PWD/Fixtures"
work="$(mktemp -d "$PWD/obj/build-XXXXXX")"
trap 'rm -rf "$work"' EXIT
cd "$work"
sdk="${ANDROID_HOME:?Set ANDROID_HOME}"
jar="${ANDROID_JAR:-$sdk/platforms/android-36.1/android.jar}"
ndk="${ANDROID_NDK_HOME:-$sdk/ndk/28.2.13676358}"
host="$(uname -s | tr '[:upper:]' '[:lower:]')-x86_64"
cc="$ndk/toolchains/llvm/prebuilt/$host/bin"
mkdir -p res/{values,values-zh,drawable,drawable-mdpi,drawable-xxhdpi,mipmap-anydpi-v26}
cat > AndroidManifest.xml <<'XML'
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    package="dev.clickapk.fixture" android:versionCode="42" android:versionName="@string/version">
    <uses-sdk android:minSdkVersion="26" android:targetSdkVersion="35"/>
    <application android:hasCode="false" android:label="@string/app_name" android:icon="@mipmap/icon">
        <activity android:name="android.app.Activity" android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.MAIN"/>
                <category android:name="android.intent.category.LAUNCHER"/>
            </intent-filter>
        </activity>
    </application>
</manifest>
XML
cat > res/values/strings.xml <<'XML'
<resources>
    <string name="app_name">Click 测试</string>
    <string name="version">4.2.0</string>
    <color name="background">#005A9C</color>
</resources>
XML
echo '<resources><string name="app_name">安装示例</string></resources>' > res/values-zh/strings.xml
cat > res/mipmap-anydpi-v26/icon.xml <<'XML'
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/background"/>
    <foreground android:drawable="@drawable/mark"/>
</adaptive-icon>
XML
cat > res/drawable/mark.xml <<'XML'
<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108">
    <path android:fillColor="#FFFFFF" android:pathData="M35 49 L49 64 L75 36 L81 42 L49 77 L29 55 Z"/>
</vector>
XML
cp res/drawable/mark.xml res/drawable-mdpi/density.xml
sed 's/#FFFFFF/#FFAABB/' res/drawable/mark.xml > res/drawable-xxhdpi/density.xml
aapt2 compile --dir res -o resources.zip
aapt2 link -I "$jar" --manifest AndroidManifest.xml --enable-compact-entries -o "$out/fixture.apk" resources.zip
aapt2 link -I "$jar" --manifest AndroidManifest.xml --proto-format -o module.apk resources.zip
unzip -qo module.apk -d module
cd module
mkdir -p manifest lib/{arm64-v8a,x86_64}
mv AndroidManifest.xml manifest/
for target in aarch64:arm64-v8a x86_64:x86_64; do
    echo 'int example() { return 42; }' | "$cc/${target%:*}-linux-android26-clang" -shared -x c - -o "lib/${target#*:}/libexample.so"
done
zip -q -r ../base.zip .
cd ..
keytool -genkeypair -keystore test.jks -alias fixture -keyalg RSA -storepass sample -keypass sample -dname CN=Fixture -validity 3650
apksigner sign --ks test.jks --ks-key-alias fixture --ks-pass pass:sample --key-pass pass:sample --v4-signing-enabled false "$out/fixture.apk"
java com.android.tools.build.bundletool.BundleToolMain build-bundle --modules=base.zip --output=fixture.aab
java com.android.tools.build.bundletool.BundleToolMain build-apks --bundle=fixture.aab --output="$out/fixture.apks" --overwrite --ks=test.jks --ks-key-alias=fixture --ks-pass=pass:sample --key-pass=pass:sample --aapt2="$(command -v aapt2)"
