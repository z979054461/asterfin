"""Source-contract regression guards, not native UI/runtime tests.

The Android overlay is separately typechecked against Android APIs. UIKit and
full native presentation still require device/simulator validation.
"""
from pathlib import Path
import os
import re

root = Path(os.environ.get("SOURCE_ROOT", Path(__file__).resolve().parents[2]))
ios = (root / "modules/mpv-player/ios/Danmaku/DanmakuOverlay.swift").read_text()
android = (root / "modules/mpv-player/android/src/main/java/expo/modules/mpvplayer/danmaku/DanmakuOverlay.kt").read_text()
expected = {"enabled", "fontScale", "opacity", "maxLines", "durationSeconds", "offsetSeconds"}

for source, begin, end in [(ios, 'onSettingsChange?([', '])'), (android, 'onSettingsChange(mapOf(', ')))')]:
    assert begin in source, "Settings changes must emit a safe preference payload"
    payload = source.split(begin, 1)[1].split(end, 1)[0]
    # Keys only; nested number() calls repeat keys but must never add config/auth.
    keys = set(re.findall(r'"([A-Za-z]+)"', payload))
    assert keys == expected, f"Only safe settings may cross bridge: {keys}"
# Android owns both controls. On iOS the SwiftUI toolbar opens a UIKit panel.
assert 'settings.text = label("settings")' in android
assert 'settings.setOnClickListener { openSettings() }' in android
assert 'text = label("close"); setOnClickListener { dismissSettings() }' in android

player = root / "modules/mpv-player/ios/NativePlayer"
top_bar = (player / "Views/PlayerTopBar.swift").read_text()
controls = (player / "Views/PlayerControlsRootView.swift").read_text()
controller = (player / "NativePlayerViewController.swift").read_text()
assert "foldsDanmaku: width <" in controls, "Compact layouts must offer a menu entry"
for condition, option in [("!foldsDanmaku", ""), ("foldsDanmaku", ", isMenuItem: true")]:
    branch = f"if {condition}, let overlay = viewModel.engine?.danmakuOverlay {{"
    entry = f"DanmakuToolbarButton(overlay: overlay, buttonSize: buttonSize{option})"
    assert branch in top_bar and entry in top_bar.split(branch, 1)[1].split("}", 1)[0], branch

button = top_bar.partition("struct DanmakuToolbarButton: View")[2]
assert 'let name = config.labels["settings"]' in button
assert "Label(name," in button and ".accessibilityLabel(name)" in button
assert "Button { overlay.toggleSettingsPanel() }" in button
assert controller.index("view.addSubview(hosting.view)") < controller.index("engine.danmakuOverlay.attachControls(to: view)")
assert "host.addSubview(settingsPanel)" in ios
toggle = ios.partition("func toggleSettingsPanel()")[2].partition("private func buildSettings()")[0]
assert "guard nativeControls, config != nil, !presentationSuppressed" in toggle
assert "settingsOpen.toggle()" in toggle and "updateControls()" in toggle
assert 'close.setTitle(config.labels["close"]' in ios
assert "close.addTarget(self, action: #selector(toggleSettingsPanel)" in ios

assert "applySettings(value, notify: false)" in ios
assert 'applySetting("enabled", decoded.optBoolean("enabled", false), notify = false)' in android
for key in ["serverUrl", "itemId", "headers", "retryKey"]:
    assert f"current.{key} == value.{key}" in ios
    transport_keys = android.split('listOf("serverUrl"', 1)[1].split(").all", 1)[0]
    if key != "serverUrl":
        assert f'"{key}"' in transport_keys
assert "config = value; resumeConfig = value" in ios
assert "sourceJson = current.toString()" in android
assert "if wasSuppressed { settingsOpen = false" in ios
assert "settingsViewport != bounds.size { settingsOpen = false" in ios
assert "if (value) dismissSettings()" in android
assert "fun clear() { dismissSettings()" in android
assert "oldw > 0 && (w != oldw || h != oldh)) dismissSettings()" in android
assert "#if os(iOS)" in ios
assert "var showNativeControls = !DeviceKind.isTelevision(context)" in android
assert "if (DeviceKind.isTelevision(context)) config = null" not in android
for platform, suffix in [("ios/NativePlayer", "swift"), ("android/src/main/java/expo/modules/mpvplayer/nativeplayer", "kt")]:
    folder = root / "modules/mpv-player" / platform
    module = (folder / f"NativePlayerModule.{suffix}").read_text()
    session = (folder / f"NativePlayerSession.{suffix}").read_text()
    assert '"onDanmakuSettingsChange"' in module
    assert 'emit("onDanmakuSettingsChange", settings)' in session
    assert "danmakuSettings = settings" in session
print("PASS: native settings source contracts (safe events, controls, in-place updates, lifecycle, TV render support)")
