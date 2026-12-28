// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Localized strings for the screenshot tool.
struct ScreenshotFeatureStrings {
    let pageTitle = "Screenshot"
    let hubDescription = "Captures an area, window or screen and annotates it"
    let captureButton = "Capture now"
    let panelCaption = "Capture an area, window or the whole screen"
    let fileNamePrefix = "Screenshot"
    let hintDrag = "Drag to select an area"
    let hintClick = "Click a window to capture it"
    let frozenSelectionHint = "Drag frozen area · Click live window"
    let hintFullScreen = "Return captures the whole screen"
    let hintCancel = "Esc cancels"
    let hintRepeat = "R repeats the last area"
    let freezeToggle = "Freeze the screen while selecting"
    let freezeCaption = "Drag for the frozen area. Click for the live window."
    let folderLabel = "Save to"
    let folderChoose = "Choose…"
    let subfolderLabel = "Subfolder pattern"
    let subfolderCaption = "Optional. Creates dated subfolders inside the folder above using %y, %year, %mo, %month, %d, %h, %mi and %s, for example %y-%mo for 24-03."
    let fileNamePatternLabel = "File name"
    let fileNamePatternCaption = "Optional. Overrides the default name using the same %y, %year, %mo, %month, %d, %h, %mi and %s tokens, plus %# for an auto-incrementing number (%## pads to 2 digits, %### to 3, and so on)."
    let fileNumberStartLabel = "Starts at"
    let fileNumberResetButton = "Reset"
    let fileNumberNextFormat = "Next: %d"
    let delayLabel = "Delay"
    let delayOff = "Off"
    let delaySecondsFormat = "%d s"
    let pointerToggle = "Include the pointer"
    let downscaleToggle = "Save at 1x size"
    let downscaleCaption = "Retina captures are saved at half their pixel size, which makes smaller files."
    let editorTitle = "Screenshot"
    let toolShortcutsTitle = "Editor tools"
    let toolShortcutsToggle = "Use tool shortcuts"
    let toolShortcutsCaption = "Click a shortcut to record a key. Digits 1–9 move the tool. Delete clears its shortcut."
    let toolShortcutReserved = "This key belongs to the editor."
    let toolSelect = "Select"
    let toolArrow = "Arrow"
    let arrowStyleLabel = "Arrow style"
    let arrowStyleFilled = "Solid"
    let arrowStyleOutline = "Outline"
    let arrowStyleOpen = "Open"
    let arrowStyleDoubleEnded = "Double-ended"
    let arrowStyleScribbly = "Scribbly"
    let toolLine = "Line"
    let toolRect = "Rectangle"
    let toolEllipse = "Ellipse"
    let toolFreehand = "Pen"
    let toolHighlight = "Highlighter"
    let toolSpotlight = "Spotlight"
    let toolText = "Text"
    let toolSticker = "Sticker"
    let toolCounter = "Number"
    let toolPixelate = "Pixelate"
    let toolRedact = "Solid block"
    let toolCrop = "Crop"
    let toolExpandCanvas = "Expand canvas"
    let moreTools = "More tools"
    let pastedImage = "Image"
    let canvasFillWhite = "White"
    let canvasFillTransparent = "Transparent"
    let canvasFillCustom = "Custom color"
    let textPlaceholder = "Text"
    let cropApply = "Crop"
    let cancel = "Cancel"
    let colorLabel = "Color"
    let strokeLabel = "Thickness"
    let fontSizeLabel = "Font size"
    let blurStrengthLabel = "Blur strength"
    let spotlightDimStrengthLabel = "Dim outside"
    let toolBlur = "Blur"
    let blurStyleLabel = "Blur style"
    let blurStyleErase = "Erase"
    let blurTextOnly = "Text only"
    let shadowLabel = "Shadows"
    let backdropLabel = "Background"
    let backdropNone = "None"
    let editButton = "Edit"
    let copyButton = "Copy"
    let saveButton = "Save"
    let saveAsButton = "Save As…"
    let pinButton = "Pin to screen"
    let copyTextButton = "Copy text"
    let discardTitle = "Discard this screenshot?"
    let discardMessage = "It was not copied or saved yet."
    let discardConfirm = "Discard"
    let copiedHUD = "Screenshot copied"
    let savedHUDFormat = "Saved to %@"
    let savedAndCopiedHUDFormat = "Saved to %@ and copied"
    let defaultActionLabel = "Default action"
    let defaultActionCaption = "Runs automatically right after capture."
    let confirmationPreviewToggle = "Show confirmation preview"
    let confirmationPreviewDurationLabel = "Confirmation duration"
    let confirmationPreviewUntilDismissed = "Until dismissed"
    let confirmationPreviewCaption = "After a successful automatic action, keep the preview available for editing or discarding."
    let defaultActionNone = "Ask each time"
    let defaultActionSaveAndCopy = "Save & Copy"
    let captureFailed = "The screen could not be captured"
    let pinOpacity = "Opacity"
    let pinClickThrough = "Ignore clicks"
    let pinCloseAll = "Close all pins"
    let backdropPaddingLabel = "Margin"
    let backdropWallpaperLabel = "Wallpaper"
    let backdropImageButton = "Image…"
    let backdropSolidLabel = "Solid"
    let backdropGradientLabel = "Gradient"
    let backdropCornersLabel = "Corners"
    let backdropSavePreset = "Save background"
    let backdropDeletePreset = "Remove"
    let backdropCustomLabel = "Custom"
    let openEditorToggle = "Open the editor right after capturing"
    let openEditorCaption = "The capture skips the floating preview and opens ready to annotate."
    let autoCopyToggle = "Copy to the clipboard automatically"
    let autoCopyCaption = "Every capture goes to the clipboard as soon as it is taken, ready to paste. Saving a file stays a separate choice."
    let copyImageOnlyToggle = "Copy as image only"
    let copyImageOnlyCaption = "Helps images paste into browsers and chat apps. Turn off for apps that need a file path."
    let addToShelfToggle = "Add to the shelf automatically"
    let addToShelfCaption = "Every capture also goes to the shelf, ready to drag into any app. One that opens in the editor goes there with Add to Shelf. Works while the shelf is on."
    let addToShelfButton = "Add to Shelf"
    let hintLoupe = "Z toggles the loupe"
    let lastRegionToggle = "Show the last capture outline"
    let highlightWindowsToggle = "Highlight the window under the pointer"
    let highlightWindowsCaption = "Turn off the blue window highlight while choosing an area. You can still click to capture a window."
    let backdropBlurLabel = "Blur"
    let scrollingCaptureButton = "Scrolling capture"
    let scrollingCaptureTitle = "Scrolling screenshot"
    let scrollingCaptureProgressHUD = "Scroll with your mouse or trackpad. Press Enter or choose Done."
    let scrollingCaptureHintOff = "S toggles scrolling"
    let scrollingCaptureHintOn = "Scrolling on"
    let scrollingCaptureTooLongHUD = "Capture stopped at the safe limit"
    let editLastCapture = "Edit latest screenshot"
    let lastCaptureMissing = "Take a screenshot first"
    let fullScreenCaptureButton = "Full screen"
    let fullScreenShortcutTitle = "Capture the whole screen"
    let bringForward = "Bring forward"
    let sendBackward = "Send backward"
    let shareButton = "Share"
    let done = "Done"
    let scrollingAutoScrollToggle = "Auto scroll"
    let scrollingAutoScrollCaption = "Scrolls the selected area and stops when no new content appears. Requires Accessibility."
    let scrollingAutoScrollProgressHUD = "Scrolling automatically. Stops at the bottom. Press Enter or Done to finish early."
    let scrollingCaptureCaption = "Choose an area, scroll with your mouse or trackpad, then press Enter or Done to join it."
    let scrollingCaptureSelectionHint = "Drag only the part of the page that moves."
    let scrollingCapturePartialHUD = "The page changed. The completed part was kept."
    let previewPositionLabel = "Preview position"
    let previewPositionAutomatic = "Automatic"
    let previewPositionTopLeft = "Top left"
    let previewPositionTopRight = "Top right"
    let previewPositionBottomLeft = "Bottom left"
    let previewPositionBottomRight = "Bottom right"
    let previewFocusToggle = "Focus the preview automatically"
    let previewFocusCaption = "Shortcuts work the moment the preview appears, but the keyboard leaves the app you were using until it closes."
    let hideBentoWindowsToggle = "Hide Bento windows"
    let editClipboardImage = "Edit clipboard image"
    let largeImageTitle = "Large image"
    let largeImageMessageFormat = "The image’s longest side exceeds 6,000 pixels. Resize it to edit."
    let editReducedImage = "Resize and Edit"
    let imageImportFailed = "The image could not be opened. Copy a readable image and try again."
    let showCaptureMenuOnShortcut = "Show capture menu when using keyboard shortcut"
    let screenCaptureTitle = "Screen capture"
    let dragOutHandleLabel = "Drag and drop"
    let loupeStartsOnToggle = "Start selection with the magnifier on"
    let loupeRememberZoomToggle = "Remember the magnifier’s last zoom"
    let loupeDefaultZoomLabel = "Default magnifier zoom"
    let loupeWheelZoomLabel = "Wheel zoom"
    let loupeZoomFast = "Fast"
    let loupeZoomStepped = "Step by step"
    let loupeZoomOptionCaption = "Hold ⌥ to temporarily use the other mode."
    let watermarkLabel = "Watermark"
    let watermarkImageLabel = "Image"
    let watermarkTextPlaceholder = "Watermark text"
    let watermarkPositionLabel = "Position"
    let watermarkSizeLabel = "Size"
    let watermarkOpacityLabel = "Opacity"
    let watermarkRotationLabel = "Rotation"
    let watermarkSavePreset = "Save watermark"
    let watermarkColorRed = "Red"
    let watermarkColorOrange = "Orange"
    let watermarkColorYellow = "Yellow"
    let watermarkColorGreen = "Green"
    let watermarkColorBlue = "Blue"
    let watermarkColorPurple = "Purple"
    let watermarkColorBlack = "Black"
    let watermarkColorWhite = "White"
    let watermarkPositionTopLeading = "Top left"
    let watermarkPositionTop = "Top center"
    let watermarkPositionTopTrailing = "Top right"
    let watermarkPositionLeading = "Center left"
    let watermarkPositionCenter = "Center"
    let watermarkPositionTrailing = "Center right"
    let watermarkPositionBottomLeading = "Bottom left"
    let watermarkPositionBottom = "Bottom center"
    let watermarkPositionBottomTrailing = "Bottom right"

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
    static func screenshot(_ language: AppLanguage) -> ScreenshotFeatureStrings { .enUS }
}

extension ScreenshotFeatureStrings {
    static let enUS = ScreenshotFeatureStrings()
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
