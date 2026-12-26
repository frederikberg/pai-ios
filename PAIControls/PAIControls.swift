import AppIntents
import SwiftUI
import WidgetKit

/// The controls Control Center, the Lock Screen and the Action button offer. Each one runs the
/// intent of the same name from `SharedIntents/`, so a control lands exactly where its shortcut
/// does.
@main
struct PAIControls: WidgetBundle {
    var body: some Widget {
        QuickActionsControl()
        UltrafastControl()
        AlarmControl()
        NewTodoControl()
        TrainerControl()
    }
}

/// A button control is a single 1x1 tile; there is no size to choose.
struct QuickActionsControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.frederikberg.pai.controls.quick-actions") {
            ControlWidgetButton(action: OpenQuickActionsIntent()) {
                Label("Quick actions", systemImage: "square.grid.2x2.fill")
            }
        }
        .displayName("Quick actions")
        .description("Open PAI's quick actions menu.")
    }
}

/// Opens a new ultra-fast chat with the keyboard up.
struct UltrafastControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.frederikberg.pai.controls.ultrafast") {
            ControlWidgetButton(action: OpenUltrafastIntent()) {
                Label("Ultra-fast", systemImage: "hare.fill")
            }
        }
        .displayName("Ultra-fast")
        .description("Start a quick chat with web search.")
    }
}

/// Opens the Alarm app straight onto its list, where "+" arms a new alarm.
struct AlarmControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.frederikberg.pai.controls.alarm") {
            ControlWidgetButton(action: OpenAlarmIntent()) {
                Label("Alarm", systemImage: "alarm.fill")
            }
        }
        .displayName("Alarm")
        .description("Open PAI's alarm app.")
    }
}

/// Opens the New todo sheet with the keyboard up, from Control Center, the Lock Screen or the
/// Action button.
struct NewTodoControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.frederikberg.pai.controls.new-todo") {
            ControlWidgetButton(action: OpenNewTodoIntent()) {
                Label("New todo", systemImage: "checkmark.circle")
            }
        }
        .displayName("New todo")
        .description("Add a todo in PAI.")
    }
}

/// Opens the Trainer with the keyboard up, from Control Center, the Lock Screen or the Action
/// button.
struct TrainerControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.frederikberg.pai.controls.trainer") {
            ControlWidgetButton(action: OpenTrainerIntent()) {
                Label("Trainer", systemImage: "graduationcap.fill")
            }
        }
        .displayName("Trainer")
        .description("Open the Trainer in PAI, ready to type or paste.")
    }
}
