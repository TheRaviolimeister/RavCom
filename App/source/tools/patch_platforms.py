#!/usr/bin/env python3
"""After `flutter create`: set app name, Android permissions (network, USB, install, microphone) and window title."""
import pathlib, re, sys

root = pathlib.Path(__file__).resolve().parent.parent
name = "RavCom"

man = root / "android/app/src/main/AndroidManifest.xml"
if man.exists():
    s = man.read_text(encoding="utf-8")
    need = [
        '<uses-permission android:name="android.permission.INTERNET"/>',
        '<uses-feature android:name="android.hardware.usb.host" android:required="false"/>',
        '<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>',
        '<uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>',
        '<uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES"/>',
        '<uses-permission android:name="android.permission.RECORD_AUDIO"/>',
    ]
    for line in need:
        if line not in s:
            s = s.replace("<application", line + "\n    <application", 1)
    s = re.sub(r'android:label="[^"]*"', 'android:label="%s"' % name, s, count=1)
    man.write_text(s, encoding="utf-8")
    print("Android-Manifest angepasst")

# Feste Signatur für Release-Builds: Schlüssel aus LR2021_KEYSTORE (CI) bzw. ~/.android/debug.keystore (lokal),
# damit Updates immer mit demselben Schlüssel signiert sind.
bg = root / "android/app/build.gradle.kts"
if bg.exists():
    s = bg.read_text(encoding="utf-8")
    if "lr2021Release" not in s:
        cfg = """    signingConfigs {
        create("lr2021Release") {
            storeFile = file(System.getenv("LR2021_KEYSTORE") ?: (System.getProperty("user.home") + "/.android/debug.keystore"))
            storePassword = System.getenv("LR2021_KEYSTORE_PASSWORD") ?: "android"
            keyAlias = System.getenv("LR2021_KEY_ALIAS") ?: "androiddebugkey"
            keyPassword = System.getenv("LR2021_KEY_PASSWORD") ?: "android"
        }
    }

    buildTypes {"""
        s = s.replace("    buildTypes {", cfg, 1)
        s = s.replace('signingConfig = signingConfigs.getByName("debug")', 'signingConfig = signingConfigs.getByName("lr2021Release")')
        bg.write_text(s, encoding="utf-8")
        print("Android-Signatur festgelegt")

gp = root / "android/gradle.properties"
if gp.exists():
    s = gp.read_text(encoding="utf-8")
    if "android.newDsl" not in s:
        s = s.rstrip() + "\nandroid.newDsl=false\n"
        gp.write_text(s, encoding="utf-8")
        print("android.newDsl=false gesetzt")

win = root / "windows/runner/main.cpp"
if win.exists():
    s = win.read_text(encoding="utf-8")
    s = s.replace('window.Create(L"lr2021_app"', 'window.Create(L"%s"' % name)
    s = s.replace("Win32Window::Size size(1280, 720);", "Win32Window::Size size(1280, 820);")
    win.write_text(s, encoding="utf-8")
    print("Windows-Fenstertitel gesetzt")

# Programmdatei „RavCom.exe“ / „RavCom“ statt lr2021_app (Windows-Suche, Taskleiste, Dateiname)
for cm in (root / "windows/CMakeLists.txt", root / "linux/CMakeLists.txt"):
    if cm.exists():
        s = cm.read_text(encoding="utf-8")
        s = re.sub(r'set\(BINARY_NAME "[^"]*"\)', 'set(BINARY_NAME "%s")' % name, s)
        cm.write_text(s, encoding="utf-8")
        print("Programmname gesetzt:", cm.parent.name)
rc = root / "windows/runner/Runner.rc"
if rc.exists():
    s = rc.read_text(encoding="utf-8")
    for k, v in (("FileDescription", name), ("InternalName", name), ("OriginalFilename", name + ".exe"),
                 ("ProductName", name), ("CompanyName", "Raviolimeister"),
                 ("LegalCopyright", "RavCom by Raviolimeister (RAV1805)")):
        s = re.sub(r'(VALUE "%s", )"[^"]*"' % k, r'\g<1>"%s"' % v, s)
    rc.write_text(s, encoding="utf-8")
    print("Windows-Programminfo gesetzt")
web = root / "web"
if (web / "index.html").exists():
    s = (web / "index.html").read_text(encoding="utf-8")
    s = re.sub(r"<title>[^<]*</title>", "<title>%s</title>" % name, s)
    s = re.sub(r'(apple-mobile-web-app-title" content=")[^"]*', r"\g<1>%s" % name, s)
    (web / "index.html").write_text(s, encoding="utf-8")
    m = web / "manifest.json"
    if m.exists():
        s = m.read_text(encoding="utf-8")
        s = re.sub(r'("(?:short_)?name": )"[^"]*"', r'\g<1>"%s"' % name, s)
        s = re.sub(r'("description": )"[^"]*"', r'\g<1>"RavCom mesh node"', s)
        m.write_text(s, encoding="utf-8")
    print("Web-Titel gesetzt")

lin = root / "linux/runner/my_application.cc"
if not lin.exists():
    lin = root / "linux/my_application.cc"
if lin.exists():
    s = lin.read_text(encoding="utf-8")
    s = s.replace('"lr2021_app"', '"%s"' % name)
    lin.write_text(s, encoding="utf-8")
    print("Linux-Fenstertitel gesetzt")
ios = root / "ios/Runner/Info.plist"
if ios.exists():
    s = ios.read_text(encoding="utf-8")
    keys = {
        "CFBundleDisplayName": "RavCom",
        "NSLocationWhenInUseUsageDescription": "Your position is shown on the map and can be shared on the mesh.",
        "NSMotionUsageDescription": "The compass turns the radar and the navigation arrow with the device.",
        "NSLocalNetworkUsageDescription": "The app connects to the RavCom node in its Wi-Fi network.",
        "NSPhotoLibraryUsageDescription": "Choose a picture or video to send over LR radio.",
        "NSCameraUsageDescription": "Take a photo to send over LR radio.",
        "NSMicrophoneUsageDescription": "Record a voice message to send over LR radio.",
        "NSBluetoothAlwaysUsageDescription": "The app connects to the RavCom node over Bluetooth.",
        "NSBluetoothPeripheralUsageDescription": "The app connects to the RavCom node over Bluetooth.",
    }
    for k, v in keys.items():
        if "<key>%s</key>" % k in s:
            s = re.sub(r"(<key>%s</key>\s*<string>)[^<]*(</string>)" % k, r"\g<1>%s\g<2>" % v, s)
        else:
            s = s.replace("<dict>", "<dict>\n\t<key>%s</key>\n\t<string>%s</string>" % (k, v), 1)
    for k in ("UIFileSharingEnabled", "LSSupportsOpeningDocumentsInPlace"):
        if "<key>%s</key>" % k not in s:
            s = s.replace("<dict>", "<dict>\n\t<key>%s</key>\n\t<true/>" % k, 1)
    ios.write_text(s, encoding="utf-8")
    print("iOS-Info.plist angepasst")

# iOS: Bluetooth-Plugin (universal_ble) braucht mindestens iOS 13.1
IOS_MIN = (13, 1)
def _ios_min(m):
    v = tuple(int(x) for x in m.group(2).split("."))
    return m.group(1) + ("%d.%d" % IOS_MIN if v < IOS_MIN else m.group(2)) + m.group(3)
pbx = root / "ios/Runner.xcodeproj/project.pbxproj"
if pbx.exists():
    s = pbx.read_text(encoding="utf-8")
    s = re.sub(r"(IPHONEOS_DEPLOYMENT_TARGET = )([0-9.]+)(;)", _ios_min, s)
    pbx.write_text(s, encoding="utf-8")
pod = root / "ios/Podfile"
if pod.exists():
    s = pod.read_text(encoding="utf-8")
    s = re.sub(r"^#?\s*platform :ios, '([0-9.]+)'", lambda m: "platform :ios, '%s'" % max(m.group(1), "%d.%d" % IOS_MIN, key=lambda v: tuple(int(x) for x in v.split("."))), s, flags=re.M)
    pod.write_text(s, encoding="utf-8")

# App-Symbol
import shutil
icons = root / "tools/icons"
for d in ["mdpi", "hdpi", "xhdpi", "xxhdpi", "xxxhdpi"]:
    dst = root / f"android/app/src/main/res/mipmap-{d}/ic_launcher.png"
    if dst.parent.exists():
        shutil.copyfile(icons / f"ic_launcher_{d}.png", dst)
ico = root / "windows/runner/resources/app_icon.ico"
if ico.parent.exists():
    shutil.copyfile(icons / "app_icon.ico", ico)
web = root / "web"
if web.exists():
    shutil.copyfile(icons / "web_favicon.png", web / "favicon.png")
    (web / "icons").mkdir(exist_ok=True)
    for n in ["Icon-192", "Icon-512", "Icon-maskable-192", "Icon-maskable-512"]:
        shutil.copyfile(icons / f"web_{n}.png", web / "icons" / f"{n}.png")
print("App-Symbol gesetzt")
# iOS-App-Symbol: alle Größen aus icon_1024.png (sips gibt es auf macOS)
appicon = root / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
if appicon.exists() and shutil.which("sips"):
    import subprocess
    for png in appicon.glob("*.png"):
        out = subprocess.run(["sips", "-g", "pixelWidth", str(png)], capture_output=True, text=True).stdout
        w = int(out.strip().split()[-1])
        shutil.copyfile(icons / "icon_1024.png", png)
        subprocess.run(["sips", "-z", str(w), str(w), str(png)], capture_output=True)
    print("iOS-App-Symbol gesetzt")
sys.exit(0)
