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
    let freezeToggle = "Freeze the screen while selecting"
    let freezeCaption = "Drag for the frozen area. Click for the live window."
    let folderLabel = "Save to"
    let folderChoose = "Choose…"
    let subfolderCaption = "Optional. Creates dated subfolders inside the folder above using %y, %year, %mo, %month, %d, %h, %mi and %s, for example %y-%mo for 24-03."
    let fileNamePatternCaption = "Optional. Overrides the default name using the same %y, %year, %mo, %month, %d, %h, %mi and %s tokens, plus %# for an auto-incrementing number (%## pads to 2 digits, %### to 3, and so on)."
    let fileNumberStartLabel = "Starts at"
    let fileNumberNextFormat = "Next: %d"
    let delaySecondsFormat = "%d s"
    let downscaleCaption = "Retina captures are saved at half their pixel size, which makes smaller files."
    let editorTitle = "Screenshot"
    let toolShortcutsTitle = "Editor tools"
    let toolArrow = "Arrow"
    let arrowStyleLabel = "Arrow style"
    let arrowStyleFilled = "Solid"
    let arrowStyleOutline = "Outline"
    let arrowStyleOpen = "Open"
    let arrowStyleDoubleEnded = "Double-ended"
    let arrowStyleScribbly = "Scribbly"
    let toolText = "Text"
    let toolSticker = "Sticker"
    let toolPixelate = "Pixelate"
    let moreTools = "More tools"
    let canvasFillCustom = "Custom color"
    let textPlaceholder = "Text"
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
    let confirmationPreviewToggle = "Show confirmation preview"
    let confirmationPreviewDurationLabel = "Confirmation duration"
    let captureFailed = "The screen could not be captured"
    let backdropPaddingLabel = "Margin"
    let backdropWallpaperLabel = "Wallpaper"
    let backdropImageButton = "Image…"
    let backdropSolidLabel = "Solid"
    let backdropGradientLabel = "Gradient"
    let backdropCornersLabel = "Corners"
    let backdropSavePreset = "Save background"
    let backdropDeletePreset = "Remove"
    let openEditorToggle = "Open the editor right after capturing"
    let openEditorCaption = "The capture skips the floating preview and opens ready to annotate."
    let autoCopyCaption = "Every capture goes to the clipboard as soon as it is taken, ready to paste. Saving a file stays a separate choice."
    let copyImageOnlyToggle = "Copy as image only"
    let copyImageOnlyCaption = "Helps images paste into browsers and chat apps. Turn off for apps that need a file path."
    let addToShelfToggle = "Add to the shelf automatically"
    let addToShelfCaption = "Every capture also goes to the shelf, ready to drag into any app. One that opens in the editor goes there with Add to Shelf. Works while the shelf is on."
    let highlightWindowsToggle = "Highlight the window under the pointer"
    let highlightWindowsCaption = "Turn off the blue window highlight while choosing an area. You can still click to capture a window."
    let backdropBlurLabel = "Blur"
    let scrollingCaptureTitle = "Scrolling screenshot"
    let scrollingCaptureProgressHUD = "Scroll with your mouse or trackpad. Press Enter or choose Done."
    let scrollingCaptureHintOff = "S toggles scrolling"
    let editLastCapture = "Edit latest screenshot"
    let fullScreenCaptureButton = "Full screen"
    let fullScreenShortcutTitle = "Capture the whole screen"
    let bringForward = "Bring forward"
    let shareButton = "Share"
    let done = "Done"
    let scrollingAutoScrollToggle = "Auto scroll"
    let scrollingAutoScrollCaption = "Scrolls the selected area and stops when no new content appears. Requires Accessibility."
    let scrollingAutoScrollProgressHUD = "Scrolling automatically. Stops at the bottom. Press Enter or Done to finish early."
    let scrollingCaptureCaption = "Choose an area, scroll with your mouse or trackpad, then press Enter or Done to join it."
    let scrollingCaptureSelectionHint = "Drag only the part of the page that moves."
    let previewPositionLabel = "Preview position"
    let previewFocusToggle = "Focus the preview automatically"
    let previewFocusCaption = "Shortcuts work the moment the preview appears, but the keyboard leaves the app you were using until it closes."
    let editClipboardImage = "Edit clipboard image"
    let editReducedImage = "Resize and Edit"
    let imageImportFailed = "The image could not be opened. Copy a readable image and try again."
    let screenCaptureTitle = "Screen capture"
    let dragOutHandleLabel = "Drag and drop"
    let loupeStartsOnToggle = "Start selection with the magnifier on"
    let watermarkLabel = "Watermark"
    let watermarkTextPlaceholder = "Watermark text"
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
