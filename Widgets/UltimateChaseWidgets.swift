import WidgetKit
import SwiftUI

/// Spec 12: the app's widget extension: the radio's home screen / lock screen widget and its Live Activity.
@main
struct UltimateChaseWidgets: WidgetBundle {
    var body: some Widget {
        RadioWidget()
        RadioLiveActivityWidget()
    }
}
