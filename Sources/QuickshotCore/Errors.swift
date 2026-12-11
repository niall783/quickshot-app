import Foundation

public enum ErrorCode: String {
    case capturePermission = "CAPTURE_PERMISSION"
    case captureLaunch = "CAPTURE_LAUNCH"
    case captureFailed = "CAPTURE_FAILED"
    case imageUnreadable = "IMAGE_UNREADABLE"
    case renderFailed = "RENDER_FAILED"
    case saveFailed = "SAVE_FAILED"
    case copyFailed = "COPY_FAILED"
    case shortcutUnavailable = "SHORTCUT_UNAVAILABLE"
    case historyReadFailed = "HISTORY_READ_FAILED"
    case historyWriteFailed = "HISTORY_WRITE_FAILED"
    case historyImageUnreadable = "HISTORY_IMAGE_UNREADABLE"
    case historyDeleteFailed = "HISTORY_DELETE_FAILED"
    case historyClearFailed = "HISTORY_CLEAR_FAILED"
    case historyBusy = "HISTORY_BUSY"
    case pdfNoScreenshots = "PDF_NO_SCREENSHOTS"
    case pdfSettingsInvalid = "PDF_SETTINGS_INVALID"
    case pdfTextTooLong = "PDF_TEXT_TOO_LONG"
    case pdfRenderFailed = "PDF_RENDER_FAILED"
    case pdfSaveFailed = "PDF_SAVE_FAILED"
    case pdfSourceUnavailable = "PDF_SOURCE_UNAVAILABLE"
    public var message: String {
        switch self {
        case .capturePermission: return "Allow Quickshot in Screen Recording settings, then try again. You may need to quit and reopen Quickshot."
        case .captureLaunch, .captureFailed: return "We couldn’t take that screenshot. Please try again."
        case .imageUnreadable: return "We couldn’t open that image. Please choose a PNG or take another screenshot."
        case .renderFailed: return "We couldn’t prepare the image. Your annotations are still here. Please try again."
        case .saveFailed: return "We couldn’t save the image. Please choose another location and try again."
        case .copyFailed: return "We couldn’t copy the image. Please try again or save it instead."
        case .shortcutUnavailable: return "The capture shortcut is already in use. You can still capture from the Quickshot menu."
        case .historyReadFailed: return "We couldn’t load screenshot history. Please try again."
        case .historyWriteFailed: return "We couldn’t save this image to history. Your edits are still here. Try again."
        case .historyImageUnreadable: return "This screenshot couldn’t be opened. Other screenshots are still available."
        case .historyDeleteFailed: return "We couldn’t delete that screenshot. Please try again."
        case .historyClearFailed: return "We couldn’t clear history. Please try again."
        case .historyBusy: return "History is busy. Please try again in a moment."
        case .pdfNoScreenshots: return "Select at least one screenshot to export as a PDF."
        case .pdfSettingsInvalid: return "Choose a paper size and a margin between 5 and 40 mm."
        case .pdfTextTooLong: return "The header or footer is too long for this page. Shorten it or choose larger paper."
        case .pdfRenderFailed: return "We couldn’t prepare the PDF. Your screenshots and annotations are still here. Please try again."
        case .pdfSaveFailed: return "We couldn’t save the PDF. Choose another location and try again."
        case .pdfSourceUnavailable: return "A selected screenshot couldn’t be loaded. Select the screenshots again before exporting a PDF."
        }
    }
}
public struct QuickshotError: Error {
    public let code: ErrorCode
    public init(_ code: ErrorCode) { self.code = code }
}
