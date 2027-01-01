import AppKit

/// Send the routing marker and the document in one Open Documents event. A
/// custom URL alone doesn't give a sandboxed app access to the document.
enum PreviewFileRequest {
    static func marker(in app: URL) -> URL {
        app.appendingPathComponent("Contents/Resources/FolioQuickPreview")
    }

    #if FOLIO_TESTFLIGHT
    static let marker = marker(in: Bundle.main.bundleURL)

    // SwiftUI sends the marker to Quick Preview and the remaining file to
    // the app delegate. Both callbacks see the same original Apple event.
    @MainActor
    static var currentFile: URL? {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventClass == kCoreEventClass, event.eventID == kAEOpenDocuments,
              let items = event.paramDescriptor(forKeyword: keyDirectObject),
              items.numberOfItems == 2, items.atIndex(1)?.fileURLValue?.path == marker.path,
              let file = items.atIndex(2)?.fileURLValue, file.isFileURL else { return nil }
        return file
    }
    #endif
}
