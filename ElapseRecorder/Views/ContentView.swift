//
//  ContentView.swift
//  ElapseRecorder
//
//  Created by KrLite on 2026/6/18.
//

import ComposableArchitecture
import Defaults
import SwiftUI

struct ContentView: View {
    let store: StoreOf<AppFeature>
    let presentation: LibraryPresentation
    let setDetailsVisible: (Bool, Bool) -> Void
    @Default(.showsLibraryDetails) private var showsDetail
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        AppView(store: store, showsDetail: $showsDetail, presentation: presentation)
            .onChange(of: showsDetail) { _, visible in setDetailsVisible(visible, !reduceMotion) }
    }
}
