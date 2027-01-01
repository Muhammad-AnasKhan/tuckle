import Foundation
import IOKit.ps
import TuckleCore

/// How far the battery is while it charges, or nil.
struct Charging: Equatable {
    var percent: Int
    var minutesLeft: Int?

    var timeLeft: String { minutesLeft.map { hoursAndMinutes(Double($0) * 60) + " to full" } ?? "" }

    static func read() -> Charging? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let values = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  values[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  values[kIOPSIsChargingKey] as? Bool == true, let percent = values[kIOPSCurrentCapacityKey] as? Int else { continue }
            // macOS says -1 until it knows.
            let minutes = values[kIOPSTimeToFullChargeKey] as? Int ?? -1
            return Charging(percent: percent, minutesLeft: minutes > 0 ? minutes : nil)
        }
        return nil
    }
}
