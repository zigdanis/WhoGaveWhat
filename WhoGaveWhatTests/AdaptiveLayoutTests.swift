import SwiftUI
import Testing

@testable import WhoGaveWhat

struct AdaptiveLayoutTests {
    @Test func compactWindowsKeepTheIPhoneLayout() {
        for isPad in [false, true] {
            let layout = AdaptiveLayout(isRegularWidth: false, isPad: isPad)
            #expect(!layout.usesFormSheets)
            #expect(!layout.placesAddActionInToolbar)
        }
    }

    @Test func onlyARegularIPadWindowMovesAddActionsToTheToolbar() {
        let iPad = AdaptiveLayout(isRegularWidth: true, isPad: true)
        #expect(iPad.usesFormSheets)
        #expect(iPad.placesAddActionInToolbar)

        // iPhone Duo's inner display is regular width but hand-held.
        let duoInner = AdaptiveLayout(isRegularWidth: true, isPad: false)
        #expect(duoInner.usesFormSheets)
        #expect(!duoInner.placesAddActionInToolbar)
    }

    @Test func insightsSplitIntoTwoColumnsOnlyWhenBothFit() {
        #expect(InsightsLayout.columnWidth == 528)
        #expect(InsightsLayout.twoColumnMinWidth == 928)
        // iPad Pro 13" portrait.
        #expect(InsightsLayout.usesTwoColumns(width: 1032, dynamicTypeSize: .large))
        // Just below the limit.
        #expect(!InsightsLayout.usesTwoColumns(width: 900, dynamicTypeSize: .large))
    }

    @Test func accessibilityTextSizesKeepInsightsInOneColumn() {
        #expect(!InsightsLayout.usesTwoColumns(width: 1376, dynamicTypeSize: .accessibility1))
    }

    @Test func pickerPopoversFitShortListsAndCapLongOnes() {
        // Header 56, padding 32, add field 76, rows 57 each.
        #expect(PickerPopover.listHeight(rows: 2) == 202)
        #expect(PickerPopover.listHeight(rows: 2, addField: true) == 278)
        #expect(PickerPopover.listHeight(rows: 40, addField: true) == 540)
    }
}
