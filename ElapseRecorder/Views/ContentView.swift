//
//  ContentView.swift
//  ElapseRecorder
//
//  Created by KrLite on 2026/6/18.
//

import Combine
import ComposableArchitecture
import SwiftUI

struct ContentView: View {
    let store: StoreOf<AppFeature>
    let detail: NSSplitViewItem
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsDetail = false

    var body: some View {
        AppView(store: store, showsDetail: $showsDetail)
            // AppKit can also collapse the pane when the user drags the divider.
            .onReceive(detail.publisher(for: \.isCollapsed)) { showsDetail = !$0 }
            .onChange(of: store.viewer.isExporting, initial: true) { _, exporting in
                detail.canCollapse = !exporting
            }
            .onChange(of: showsDetail) { _, visible in
                if !visible { store.send(.viewer(.quickLookURLChanged(nil))) }
                guard detail.isCollapsed == visible else { return }
                if reduceMotion {
                    detail.isCollapsed = !visible
                } else {
                    detail.animator().isCollapsed = !visible
                }
            }
    }
}
