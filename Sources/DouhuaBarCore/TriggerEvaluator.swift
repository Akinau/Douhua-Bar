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

    public init(
        isOnBattery: Bool = false,
        isDarkMode: Bool = false,
        screenCount: Int = 1,
        hasBuiltInDisplay: Bool = true,
        isMicrophoneActive: Bool = false,
        isScreenSharingActive: Bool = false,
        frontmostBundleIdentifier: String? = nil,
        frontmostAppName: String? = nil
    ) {
        self.isOnBattery = isOnBattery
        self.isDarkMode = isDarkMode
        self.screenCount = screenCount
        self.hasBuiltInDisplay = hasBuiltInDisplay
        self.isMicrophoneActive = isMicrophoneActive
        self.isScreenSharingActive = isScreenSharingActive
        self.frontmostBundleIdentifier = frontmostBundleIdentifier
        self.frontmostAppName = frontmostAppName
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
}
