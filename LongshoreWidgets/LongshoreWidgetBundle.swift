import WidgetKit
import SwiftUI

@main
struct LongshoreWidgetBundle: WidgetBundle {
    var body: some Widget {
        LongshoreStatusWidget()
        OperationLiveActivity()
        if #available(iOS 18.0, *) {
            LongshoreControlWidget()
        }
    }
}
