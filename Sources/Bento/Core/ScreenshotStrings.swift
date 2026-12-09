// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Localized strings for the screenshot tool.
struct ScreenshotFeatureStrings {
    let pageTitle: String
    let hubDescription: String
    let captureButton: String
    let panelCaption: String
    let fileNamePrefix: String
    let hintDrag: String
    let hintClick: String
    let frozenSelectionHint: String
    let hintFullScreen: String
    let hintCancel: String
    let hintRepeat: String
    let freezeToggle: String
    let freezeCaption: String
    let folderLabel: String
    let folderChoose: String
    let subfolderLabel: String
    let subfolderCaption: String
    let fileNamePatternLabel: String
    let fileNamePatternCaption: String
    let fileNumberStartLabel: String
    let fileNumberResetButton: String
    let fileNumberNextFormat: String
    let delayLabel: String
    let delayOff: String
    let delaySecondsFormat: String
    let pointerToggle: String
    let downscaleToggle: String
    let downscaleCaption: String
    let editorTitle: String
    let toolShortcutsTitle: String
    let toolShortcutsToggle: String
    let toolShortcutsCaption: String
    let toolShortcutReserved: String
    let toolSelect: String
    let toolArrow: String
    let arrowStyleLabel: String
    let arrowStyleFilled: String
    let arrowStyleOutline: String
    let arrowStyleOpen: String
    let arrowStyleDoubleEnded: String
    let arrowStyleScribbly: String
    let toolLine: String
    let toolRect: String
    let toolEllipse: String
    let toolFreehand: String
    let toolHighlight: String
    let toolSpotlight: String
    let toolText: String
    let toolSticker: String
    let toolCounter: String
    let toolPixelate: String
    let toolRedact: String
    let toolCrop: String
    let toolExpandCanvas: String
    let moreTools: String
    let pastedImage: String
    let canvasFillWhite: String
    let canvasFillTransparent: String
    let canvasFillCustom: String
    let textPlaceholder: String
    let cropApply: String
    let cancel: String
    let colorLabel: String
    let strokeLabel: String
    let fontSizeLabel: String
    let blurStrengthLabel: String
    let spotlightDimStrengthLabel: String
    let toolBlur: String
    let blurStyleLabel: String
    let blurStyleErase: String
    let blurTextOnly: String
    let shadowLabel: String
    let backdropLabel: String
    let backdropNone: String
    let editButton: String
    let copyButton: String
    let saveButton: String
    let saveAsButton: String
    let pinButton: String
    let copyTextButton: String
    let discardTitle: String
    let discardMessage: String
    let discardConfirm: String
    let copiedHUD: String
    let savedHUDFormat: String
    let savedAndCopiedHUDFormat: String
    let defaultActionLabel: String
    let defaultActionCaption: String
    let confirmationPreviewToggle: String
    let confirmationPreviewDurationLabel: String
    let confirmationPreviewUntilDismissed: String
    let confirmationPreviewCaption: String
    let defaultActionNone: String
    let defaultActionSaveAndCopy: String
    let captureFailed: String
    let pinOpacity: String
    let pinClickThrough: String
    let pinCloseAll: String
    let backdropPaddingLabel: String
    let backdropWallpaperLabel: String
    let backdropImageButton: String
    let backdropSolidLabel: String
    let backdropGradientLabel: String
    let backdropCornersLabel: String
    let backdropSavePreset: String
    let backdropDeletePreset: String
    let backdropCustomLabel: String
    let openEditorToggle: String
    let openEditorCaption: String
    let autoCopyToggle: String
    let autoCopyCaption: String
    let copyImageOnlyToggle: String
    let copyImageOnlyCaption: String
    let addToShelfToggle: String
    let addToShelfCaption: String
    let addToShelfButton: String
    let hintLoupe: String
    let lastRegionToggle: String
    let highlightWindowsToggle: String
    let highlightWindowsCaption: String
    let backdropBlurLabel: String
    let scrollingCaptureButton: String
    let scrollingCaptureTitle: String
    let scrollingCaptureProgressHUD: String
    let scrollingCaptureHintOff: String
    let scrollingCaptureHintOn: String
    let scrollingCaptureTooLongHUD: String
    let editLastCapture: String
    let lastCaptureMissing: String
    let fullScreenCaptureButton: String
    let fullScreenShortcutTitle: String
    let bringForward: String
    let sendBackward: String
    let shareButton: String
    let done: String
    let scrollingAutoScrollToggle: String
    let scrollingAutoScrollCaption: String
    let scrollingAutoScrollProgressHUD: String
    let scrollingCaptureCaption: String
    let scrollingCaptureSelectionHint: String
    let scrollingCapturePartialHUD: String
    let previewPositionLabel: String
    let previewPositionAutomatic: String
    let previewPositionTopLeft: String
    let previewPositionTopRight: String
    let previewPositionBottomLeft: String
    let previewPositionBottomRight: String
    let previewFocusToggle: String
    let previewFocusCaption: String
    let hideBentoWindowsToggle: String
    let editClipboardImage: String
    let largeImageTitle: String
    let largeImageMessageFormat: String
    let editReducedImage: String
    let imageImportFailed: String
    let showCaptureMenuOnShortcut: String
    let screenCaptureTitle: String
    let dragOutHandleLabel: String
    let loupeStartsOnToggle: String
    let loupeRememberZoomToggle: String
    let loupeDefaultZoomLabel: String
    let loupeWheelZoomLabel: String
    let loupeZoomFast: String
    let loupeZoomStepped: String
    let loupeZoomOptionCaption: String
    let watermarkLabel: String
    let watermarkImageLabel: String
    let watermarkTextPlaceholder: String
    let watermarkPositionLabel: String
    let watermarkSizeLabel: String
    let watermarkOpacityLabel: String
    let watermarkRotationLabel: String
    let watermarkSavePreset: String
    let watermarkColorRed: String
    let watermarkColorOrange: String
    let watermarkColorYellow: String
    let watermarkColorGreen: String
    let watermarkColorBlue: String
    let watermarkColorPurple: String
    let watermarkColorBlack: String
    let watermarkColorWhite: String
    let watermarkPositionTopLeading: String
    let watermarkPositionTop: String
    let watermarkPositionTopTrailing: String
    let watermarkPositionLeading: String
    let watermarkPositionCenter: String
    let watermarkPositionTrailing: String
    let watermarkPositionBottomLeading: String
    let watermarkPositionBottom: String
    let watermarkPositionBottomTrailing: String

    func watermarkColorName(_ color: ScreenshotSupport.ColorID) -> String {
        switch color {
        case .red: return watermarkColorRed
        case .orange: return watermarkColorOrange
        case .yellow: return watermarkColorYellow
        case .green: return watermarkColorGreen
        case .blue: return watermarkColorBlue
        case .purple: return watermarkColorPurple
        case .black: return watermarkColorBlack
        case .white: return watermarkColorWhite
        }
    }

    func watermarkPositionName(_ anchor: ScreenshotSupport.WatermarkStyle.Anchor) -> String {
        switch anchor {
        case .topLeading: return watermarkPositionTopLeading
        case .top: return watermarkPositionTop
        case .topTrailing: return watermarkPositionTopTrailing
        case .leading: return watermarkPositionLeading
        case .center: return watermarkPositionCenter
        case .trailing: return watermarkPositionTrailing
        case .bottomLeading: return watermarkPositionBottomLeading
        case .bottom: return watermarkPositionBottom
        case .bottomTrailing: return watermarkPositionBottomTrailing
        }
    }
}

extension FeatureStrings {
    static func screenshot(_ language: AppLanguage) -> ScreenshotFeatureStrings {
        switch language {
        case .enUS: return .enUS
        }
    }
}

extension ScreenshotFeatureStrings {
    static let enUS = ScreenshotFeatureStrings(
        pageTitle: "Screenshot",
        hubDescription: "Captures an area, window or screen and annotates it",
        captureButton: "Capture now",
        panelCaption: "Capture an area, window or the whole screen",
        fileNamePrefix: "Screenshot",
        hintDrag: "Drag to select an area",
        hintClick: "Click a window to capture it",
        frozenSelectionHint: "Drag frozen area · Click live window",
        hintFullScreen: "Return captures the whole screen",
        hintCancel: "Esc cancels",
        hintRepeat: "R repeats the last area",
        freezeToggle: "Freeze the screen while selecting",
        freezeCaption: "Drag for the frozen area. Click for the live window.",
        folderLabel: "Save to",
        folderChoose: "Choose…",
        subfolderLabel: "Subfolder pattern",
        subfolderCaption: "Optional. Creates dated subfolders inside the folder above using %y, %year, %mo, %month, %d, %h, %mi and %s, for example %y-%mo for 24-03.",
        fileNamePatternLabel: "File name",
        fileNamePatternCaption: "Optional. Overrides the default name using the same %y, %year, %mo, %month, %d, %h, %mi and %s tokens, plus %# for an auto-incrementing number (%## pads to 2 digits, %### to 3, and so on).",
        fileNumberStartLabel: "Starts at",
        fileNumberResetButton: "Reset",
        fileNumberNextFormat: "Next: %d",
        delayLabel: "Delay",
        delayOff: "Off",
        delaySecondsFormat: "%d s",
        pointerToggle: "Include the pointer",
        downscaleToggle: "Save at 1x size",
        downscaleCaption: "Retina captures are saved at half their pixel size, which makes smaller files.",
        editorTitle: "Screenshot",
        toolShortcutsTitle: "Editor tools",
        toolShortcutsToggle: "Use tool shortcuts",
        toolShortcutsCaption: "Click a shortcut to record a key. Digits 1–9 move the tool. Delete clears its shortcut.",
        toolShortcutReserved: "This key belongs to the editor.",
        toolSelect: "Select",
        toolArrow: "Arrow",
        arrowStyleLabel: "Arrow style",
        arrowStyleFilled: "Solid",
        arrowStyleOutline: "Outline",
        arrowStyleOpen: "Open",
        arrowStyleDoubleEnded: "Double-ended",
        arrowStyleScribbly: "Scribbly",
        toolLine: "Line",
        toolRect: "Rectangle",
        toolEllipse: "Ellipse",
        toolFreehand: "Pen",
        toolHighlight: "Highlighter",
        toolSpotlight: "Spotlight",
        toolText: "Text",
        toolSticker: "Sticker",
        toolCounter: "Number",
        toolPixelate: "Pixelate",
        toolRedact: "Solid block",
        toolCrop: "Crop",
        toolExpandCanvas: "Expand canvas",
        moreTools: "More tools",
        pastedImage: "Image",
        canvasFillWhite: "White",
        canvasFillTransparent: "Transparent",
        canvasFillCustom: "Custom color",
        textPlaceholder: "Text",
        cropApply: "Crop",
        cancel: "Cancel",
        colorLabel: "Color",
        strokeLabel: "Thickness",
        fontSizeLabel: "Font size",
        blurStrengthLabel: "Blur strength",
        spotlightDimStrengthLabel: "Dim outside",
        toolBlur: "Blur",
        blurStyleLabel: "Blur style",
        blurStyleErase: "Erase",
        blurTextOnly: "Text only",
        shadowLabel: "Shadows",
        backdropLabel: "Background",
        backdropNone: "None",
        editButton: "Edit",
        copyButton: "Copy",
        saveButton: "Save",
        saveAsButton: "Save As…",
        pinButton: "Pin to screen",
        copyTextButton: "Copy text",
        discardTitle: "Discard this screenshot?",
        discardMessage: "It was not copied or saved yet.",
        discardConfirm: "Discard",
        copiedHUD: "Screenshot copied",
        savedHUDFormat: "Saved to %@",
        savedAndCopiedHUDFormat: "Saved to %@ and copied",
        defaultActionLabel: "Default action",
        defaultActionCaption: "Runs automatically right after capture.",
        confirmationPreviewToggle: "Show confirmation preview",
        confirmationPreviewDurationLabel: "Confirmation duration",
        confirmationPreviewUntilDismissed: "Until dismissed",
        confirmationPreviewCaption: "After a successful automatic action, keep the preview available for editing or discarding.",
        defaultActionNone: "Ask each time",
        defaultActionSaveAndCopy: "Save & Copy",
        captureFailed: "The screen could not be captured",
        pinOpacity: "Opacity",
        pinClickThrough: "Ignore clicks",
        pinCloseAll: "Close all pins",
        backdropPaddingLabel: "Margin",
        backdropWallpaperLabel: "Wallpaper",
        backdropImageButton: "Image…",
        backdropSolidLabel: "Solid",
        backdropGradientLabel: "Gradient",
        backdropCornersLabel: "Corners",
        backdropSavePreset: "Save background",
        backdropDeletePreset: "Remove",
        backdropCustomLabel: "Custom",
        openEditorToggle: "Open the editor right after capturing",
        openEditorCaption: "The capture skips the floating preview and opens ready to annotate.",
        autoCopyToggle: "Copy to the clipboard automatically",
        autoCopyCaption: "Every capture goes to the clipboard as soon as it is taken, ready to paste. Saving a file stays a separate choice.",
        copyImageOnlyToggle: "Copy as image only",
        copyImageOnlyCaption: "Helps images paste into browsers and chat apps. Turn off for apps that need a file path.",
        addToShelfToggle: "Add to the shelf automatically",
        addToShelfCaption: "Every capture also goes to the shelf, ready to drag into any app. One that opens in the editor goes there with Add to Shelf. Works while the shelf is on.",
        addToShelfButton: "Add to Shelf",
        hintLoupe: "Z toggles the loupe",
        lastRegionToggle: "Show the last capture outline",
        highlightWindowsToggle: "Highlight the window under the pointer",
        highlightWindowsCaption: "Turn off the blue window highlight while choosing an area. You can still click to capture a window.",
        backdropBlurLabel: "Blur",
        scrollingCaptureButton: "Scrolling capture",
        scrollingCaptureTitle: "Scrolling screenshot",
        scrollingCaptureProgressHUD: "Scroll with your mouse or trackpad. Press Enter or choose Done.",
        scrollingCaptureHintOff: "S toggles scrolling",
        scrollingCaptureHintOn: "Scrolling on",
        scrollingCaptureTooLongHUD: "Capture stopped at the safe limit",
        editLastCapture: "Edit latest screenshot",
        lastCaptureMissing: "Take a screenshot first",
        fullScreenCaptureButton: "Full screen",
        fullScreenShortcutTitle: "Capture the whole screen",
        bringForward: "Bring forward",
        sendBackward: "Send backward",
        shareButton: "Share",
        done: "Done",
        scrollingAutoScrollToggle: "Auto scroll",
        scrollingAutoScrollCaption: "Scrolls the selected area and stops when no new content appears. Requires Accessibility.",
        scrollingAutoScrollProgressHUD: "Scrolling automatically. Stops at the bottom. Press Enter or Done to finish early.",
        scrollingCaptureCaption: "Choose an area, scroll with your mouse or trackpad, then press Enter or Done to join it.",
        scrollingCaptureSelectionHint: "Drag only the part of the page that moves.",
        scrollingCapturePartialHUD: "The page changed. The completed part was kept.",
        previewPositionLabel: "Preview position",
        previewPositionAutomatic: "Automatic",
        previewPositionTopLeft: "Top left",
        previewPositionTopRight: "Top right",
        previewPositionBottomLeft: "Bottom left",
        previewPositionBottomRight: "Bottom right",
        previewFocusToggle: "Focus the preview automatically",
        previewFocusCaption: "Shortcuts work the moment the preview appears, but the keyboard leaves the app you were using until it closes.",
        hideBentoWindowsToggle: "Hide Bento windows",
        editClipboardImage: "Edit clipboard image",
        largeImageTitle: "Large image",
        largeImageMessageFormat: "The image’s longest side exceeds 6,000 pixels. Resize it to edit.",
        editReducedImage: "Resize and Edit",
        imageImportFailed: "The image could not be opened. Copy a readable image and try again.",
        showCaptureMenuOnShortcut: "Show capture menu when using keyboard shortcut",
        screenCaptureTitle: "Screen capture",
        dragOutHandleLabel: "Drag and drop",
        loupeStartsOnToggle: "Start selection with the magnifier on",
        loupeRememberZoomToggle: "Remember the magnifier’s last zoom",
        loupeDefaultZoomLabel: "Default magnifier zoom",
        loupeWheelZoomLabel: "Wheel zoom",
        loupeZoomFast: "Fast",
        loupeZoomStepped: "Step by step",
        loupeZoomOptionCaption: "Hold ⌥ to temporarily use the other mode.",
        watermarkLabel: "Watermark",
        watermarkImageLabel: "Image",
        watermarkTextPlaceholder: "Watermark text",
        watermarkPositionLabel: "Position",
        watermarkSizeLabel: "Size",
        watermarkOpacityLabel: "Opacity",
        watermarkRotationLabel: "Rotation",
        watermarkSavePreset: "Save watermark",
        watermarkColorRed: "Red",
        watermarkColorOrange: "Orange",
        watermarkColorYellow: "Yellow",
        watermarkColorGreen: "Green",
        watermarkColorBlue: "Blue",
        watermarkColorPurple: "Purple",
        watermarkColorBlack: "Black",
        watermarkColorWhite: "White",
        watermarkPositionTopLeading: "Top left",
        watermarkPositionTop: "Top center",
        watermarkPositionTopTrailing: "Top right",
        watermarkPositionLeading: "Center left",
        watermarkPositionCenter: "Center",
        watermarkPositionTrailing: "Center right",
        watermarkPositionBottomLeading: "Bottom left",
        watermarkPositionBottom: "Bottom center",
        watermarkPositionBottomTrailing: "Bottom right"
    )

}

extension ScreenshotFeatureStrings {
    func blurStyleTitle(_ style: ScreenshotSupport.BlurStyleID) -> String {
        switch style {
        case .pixelate: return toolPixelate
        case .blur: return toolBlur
        case .erase: return blurStyleErase
        }
    }

    func arrowStyleTitle(_ style: ScreenshotSupport.ArrowStyleID) -> String {
        switch style {
        case .filled: return arrowStyleFilled
        case .outline: return arrowStyleOutline
        case .open: return arrowStyleOpen
        case .doubleEnded: return arrowStyleDoubleEnded
        case .scribbly: return arrowStyleScribbly
        }
    }
}
