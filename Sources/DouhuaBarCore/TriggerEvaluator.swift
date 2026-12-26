import Foundation

public struct SystemContextSnapshot: Equatable, Sendable {
    public var isOnBattery: Bool
    public var isDarkMode: Bool
    public var screenCount: Int
    public var hasBuiltInDisplay: Bool
    public var isMicrophoneActive: Bool
    public var isScreenSharingActive: Bool
    public var frontmostBundleIdentifier: String?
    public var frontmostAppName: String?
    public var batteryPercent: Int
    public var currentWiFiSSID: String?
    public var currentMinuteOfDay: Int

    public init(
        isOnBattery: Bool = false,
        isDarkMode: Bool = false,
        screenCount: Int = 1,
        hasBuiltInDisplay: Bool = true,
        isMicrophoneActive: Bool = false,
        isScreenSharingActive: Bool = false,
        frontmostBundleIdentifier: String? = nil,
        frontmostAppName: String? = nil,
        batteryPercent: Int = 100,
        currentWiFiSSID: String? = nil,
        currentMinuteOfDay: Int = 0
    ) {
        self.isOnBattery = isOnBattery
        self.isDarkMode = isDarkMode
        self.screenCount = screenCount
        self.hasBuiltInDisplay = hasBuiltInDisplay
        self.isMicrophoneActive = isMicrophoneActive
        self.isScreenSharingActive = isScreenSharingActive
        self.frontmostBundleIdentifier = frontmostBundleIdentifier
        self.frontmostAppName = frontmostAppName
        self.batteryPercent = min(max(batteryPercent, 0), 100)
        self.currentWiFiSSID = currentWiFiSSID
        self.currentMinuteOfDay = min(max(currentMinuteOfDay, 0), 1439)
    }

    public var isBuiltInDisplayOnly: Bool {
        hasBuiltInDisplay && screenCount <= 1
    }

    public var hasExternalDisplay: Bool {
        screenCount > 1 || !hasBuiltInDisplay
    }
}

public enum TriggerEvaluator {
    public static func matches(condition: TriggerCondition, context: SystemContextSnapshot) -> Bool {
        switch condition {
        case .batteryPower:
            return context.isOnBattery
        case .acPower:
            return !context.isOnBattery
        case .darkMode:
            return context.isDarkMode
        case .lightMode:
            return !context.isDarkMode
        case .builtInDisplayOnly:
            return context.isBuiltInDisplayOnly
        case .externalDisplayConnected:
            return context.hasExternalDisplay
        case .microphoneActive:
            return context.isMicrophoneActive
        case .screenSharingActive:
            return context.isScreenSharingActive
        case .frontmostApp(let bundleIdentifier, _):
            return context.frontmostBundleIdentifier?.caseInsensitiveCompare(bundleIdentifier) == .orderedSame
        case .wifiSSID(let targetSSID):
            let trimmedTarget = targetSSID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedTarget.isEmpty,
                  let currentSSID = context.currentWiFiSSID?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !currentSSID.isEmpty else {
                return false
            }
            return currentSSID.caseInsensitiveCompare(trimmedTarget) == .orderedSame
        case .batteryBelow(let percent):
            let clamped = min(max(percent, 5), 95)
            return context.isOnBattery && context.batteryPercent <= clamped
        case .timeSchedule(let startMinutes, let endMinutes):
            let start = min(max(startMinutes, 0), 1439)
            let end = min(max(endMinutes, 0), 1439)
            let minute = min(max(context.currentMinuteOfDay, 0), 1439)
            if start == end {
                return false
            } else if start < end {
                return minute >= start && minute < end
            } else {
                // Overnight window (e.g. 22:00 -> 07:00)
                return minute >= start || minute < end
            }
        }
    }

    public static func newlyActivatedTriggers(
        triggers: [AutomationTrigger],
        previous: SystemContextSnapshot?,
        current: SystemContextSnapshot
    ) -> [AutomationTrigger] {
        triggers.filter { trigger in
            guard trigger.isEnabled else { return false }
            let nowMatches = matches(condition: trigger.condition, context: current)
            guard nowMatches else { return false }
            if let previous {
                return !matches(condition: trigger.condition, context: previous)
            }
            return true
        }
    }

    public static func newlyDeactivatedTriggers(
        triggers: [AutomationTrigger],
        previous: SystemContextSnapshot?,
        current: SystemContextSnapshot
    ) -> [AutomationTrigger] {
        guard let previous else { return [] }
        return triggers.filter { trigger in
            guard trigger.isEnabled, trigger.restorationPolicy == .restorePrevious else { return false }
            return matches(condition: trigger.condition, context: previous)
                && !matches(condition: trigger.condition, context: current)
        }
    }
}
