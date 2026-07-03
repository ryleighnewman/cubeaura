import AuraKit
import Foundation

// Headless verification of the bidirectional serial protocol. The device only
// processes one buffered command per new read, so commands are spaced out.

func extractJSON(_ s: String) -> String {
    guard let a = s.firstIndex(of: "{"), let b = s.lastIndex(of: "}"), a < b else { return s }
    return String(s[a...b])
}

let args = CommandLine.arguments

// Offline self-test: generate a sample xlsx so its structure can be validated
// (unzip -t, xmllint) without the GUI or the device.
if args.count > 1 && args[1] == "xlsx" {
    let n = 40
    var cats: [String] = [], vals: [Double] = []
    for i in 0..<n { cats.append(String(format: "10-01 12:%02d:00", i)); vals.append(Double(10 + (i % 9) * 4)) }
    let data = XLSXExport.build(chartTitle: "AQI over time", categoryAxis: "Time", valueAxis: "AQI",
                                categories: cats,
                                columns: [XLSXExport.Column(header: "AQI", values: vals)],
                                chartColumnIndex: 0)
    let url = URL(fileURLWithPath: "/tmp/aura-sample.xlsx")
    do { try data.write(to: url); print("wrote \(url.path) (\(data.count) bytes)") }
    catch { FileHandle.standardError.write(Data("write failed: \(error)\n".utf8)); exit(1) }
    exit(0)
}

let port = args.count > 1
    ? args[1]
    : (SerialPort.availablePorts().first { $0.contains("usbmodem") || $0.contains("usbserial") } ?? "")

guard !port.isEmpty else {
    FileHandle.standardError.write(Data("No serial port found.\n".utf8))
    exit(1)
}

print("Probing \(port) via AuraKit…")
let serial = SerialPort()
do { try serial.open(path: port) } catch {
    FileHandle.standardError.write(Data("open failed: \(error.localizedDescription)\n".utf8))
    exit(1)
}

Task.detached {
    try? await Task.sleep(for: .milliseconds(300))
    serial.write("{\"cmd\":\"get_config\"}\n")
    try? await Task.sleep(for: .milliseconds(450))
    serial.write("{\"cmd\":\"get_history_info\"}\n")
    try? await Task.sleep(for: .milliseconds(450))
    serial.write("{\"cmd\":\"get_history\",\"start\":0,\"count\":3}\n")
    try? await Task.sleep(for: .seconds(3))
    serial.close()
}

var sensorCount = 0
var sawConfig = false, sawInfo = false, sawHistory = false
for await line in serial.lines() {
    if line.contains("\"config\"") {
        sawConfig = true; print("CONFIG  →", extractJSON(line))
    } else if line.contains("\"history_info\"") {
        sawInfo = true; print("INFO    →", extractJSON(line))
    } else if line.contains("\"history\"") {
        sawHistory = true
        let j = extractJSON(line)
        print("HISTORY →", String(j.prefix(420)), j.count > 420 ? "…(\(j.count)B)" : "")
    } else if let r = Reading.parse(line: line) {
        sensorCount += 1
        if sensorCount <= 2 {
            print("SENSOR  →  aqi=\(r.aqi)  eco2=\(r.eco2)ppm  tvoc=\(r.etvoc)ppb  temp=\(r.temperatureC)°C")
        }
    }
}

print("\nResult: config=\(sawConfig)  history_info=\(sawInfo)  history=\(sawHistory)  sensors=\(sensorCount)")
exit((sawConfig && sawInfo && sawHistory) ? 0 : 2)
