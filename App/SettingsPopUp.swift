//  SettingsPopUp.swift — the pop-up menu of a Settings row.

import SwiftUI

/// A Settings pop-up: the stock pop-up while its 13-pt title matches the row labels; from
/// .xxLarge a pull-down whose title follows the text size (as the wallpaper's Style row).
/// Console: the pop-up key (ConsoleMenuPicker) at every text size.
struct SettingsPopUp<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(title: String, value: Value)]
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.console) private var console

    var body: some View {
        if console {
            ConsoleMenuPicker(title: title, selection: $selection, options: options)
        } else if typeSize < SettingsMetrics.scaledControlsFrom {
            picker.labelsHidden().fixedSize()
        } else {
            Menu {
                picker.pickerStyle(.inline).labelsHidden()
            } label: {
                Text(options.first { $0.value == selection }?.title ?? "")
                    .textRole(.body)
                    .lineLimit(1)
            }
            .menuStyle(.button)
            .fixedSize()
        }
    }

    private var picker: some View {
        Picker(title, selection: $selection) {
            ForEach(options.indices, id: \.self) { i in Text(options[i].title).tag(options[i].value) }
        }
    }
}
