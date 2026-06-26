import WidgetKit
import SwiftUI

@main
struct DockhandWidgetBundle: WidgetBundle {
    var body: some Widget {
        DockhandStatusWidget()
        if #available(iOS 18.0, *) {
            DockhandControlWidget()
        }
    }
}
