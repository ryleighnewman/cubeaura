import Foundation

/// Firmware reference data for the AirCube.
///
/// The AirCube does not report its exact firmware version over the USB serial
/// protocol Aura speaks. This was established from the firmware source and
/// confirmed against live hardware:
///
///  1. The serial protocol has no version command. Its complete command set is
///     `get_config`, `get_history_info`, `get_history`, `clear_history`,
///     `set_intensity`, and `set_readout_period` (confirmed in the firmware's
///     `serial_protocol.c` and the published protocol reference). `get_config`
///     returns only LED intensity and readout period, never a version.
///
///  2. ESP-IDF prints the version in its boot banner, but the firmware emits it
///     before installing its USB-Serial-JTAG console driver, so a host that
///     attaches after the device has booted never receives it. Two live reboots
///     confirmed the first line a host ever sees is the firmware's own
///     "USB-Serial-JTAG driver installed" log at boot tick ~405 ms.
///
/// The version is not hidden everywhere, though. The firmware loads
/// `app_desc->version` into the Zigbee Basic cluster SWBuildID attribute (see
/// `zigbee.c`), so a Zigbee coordinator such as Home Assistant can read the exact
/// version. And over USB, Aura can still infer the generation: the device only
/// began sending the separate `aqi_s` field (with `aqi` as the canonical
/// TVOC-derived value) in firmware 1.5.0, so any reading Aura can parse came from
/// 1.5.0 or newer.
public enum Firmware {
    /// Newest firmware published on the AirCube GitHub when this build shipped.
    /// Single source of truth: https://github.com/StuckAtPrototype/AirCube
    /// (`firmware/version.txt`). Bump this when updating the app.
    public static let latestKnown = "1.5.2"

    /// The generation we can prove from the live data shape (the `aqi_s` field
    /// arrived in 1.5.0). A floor, not the exact version.
    public static let inferredFloor = "1.5.0 or newer"

    /// Live list of every published firmware build.
    public static let releasesURL = URL(string: "https://github.com/StuckAtPrototype/AirCube/releases")!

    /// Step-by-step browser-based update guide (ESP Launchpad over WebUSB).
    public static let updateGuideURL = URL(string: "https://github.com/StuckAtPrototype/AirCube/blob/master/FIRMWARE_UPDATE.md")!

    /// What to display for the version installed on the connected device. Aura can
    /// only bound it from the live data, so this is the inferred floor when a
    /// reading is in hand, or a neutral note when nothing is being received.
    public static func installed(from reading: Reading?) -> String {
        reading == nil ? "Not reported over USB" : inferredFloor
    }

    /// Plain-language explanation of why the exact installed version isn't shown,
    /// what Aura can still tell, and where the exact version does live.
    public static let installedExplanation = """
    The AirCube does not send its exact firmware version over USB. The version is \
    in the boot log, which the device prints before its USB connection is ready, so \
    an app that connects afterward never sees it, and the serial protocol has no \
    version command. Aura can still tell from the live data that you are on 1.5.0 \
    or newer, because the AQI-S field it reads only exists from 1.5.0 on. To see \
    the exact version, pair the AirCube with a Zigbee hub such as Home Assistant, \
    which reads it from the device's SWBuildID, or update to the latest below.
    """
}
