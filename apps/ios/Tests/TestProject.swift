import Foundation

private final class TestResourceBundle: NSObject {}
enum TestProject {
    static var url: URL {
        get throws {
            guard let url = Bundle(for: TestResourceBundle.self).url(forResource: "Reading Project", withExtension: nil) else {
                throw CocoaError(.fileNoSuchFile)
            }
            return url
        }
    }
}
