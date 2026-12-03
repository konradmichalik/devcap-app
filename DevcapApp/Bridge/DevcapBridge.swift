import Foundation

struct ScanFailure: Error, Equatable {
    let message: String
}

enum DevcapBridge {
    private struct Envelope: Decodable {
        let ok: Bool
        let projects: [ProjectLog]?
        let error: String?
    }

    static func scan(path: String, period: String, author: String?) -> Result<[ProjectLog], ScanFailure> {
        let shown = (path as NSString).abbreviatingWithTildeInPath
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return .failure(ScanFailure(message: "The scan folder \(shown) does not exist."))
        }
        guard FileManager.default.isReadableFile(atPath: path) else {
            return .failure(ScanFailure(message: "The scan folder \(shown) cannot be read."))
        }

        let result = path.withCString { pathPtr in
            period.withCString { periodPtr in
                if let author = author {
                    author.withCString { authorPtr in
                        devcap_scan(pathPtr, periodPtr, authorPtr)
                    }
                } else {
                    devcap_scan(pathPtr, periodPtr, nil)
                }
            }
        }

        guard let ptr = result else {
            return .failure(ScanFailure(message: "The scan returned no result."))
        }
        defer { devcap_free_string(ptr) }

        return decode(String(cString: ptr))
    }

    static func decode(_ json: String) -> Result<[ProjectLog], ScanFailure> {
        do {
            let envelope = try JSONDecoder().decode(Envelope.self, from: Data(json.utf8))
            if envelope.ok {
                guard let projects = envelope.projects else {
                    return .failure(ScanFailure(message: "The scan result contained no project list."))
                }
                return .success(projects)
            }
            return .failure(ScanFailure(message: envelope.error ?? "The scan failed."))
        } catch {
            return .failure(ScanFailure(message: "The scan result could not be read: \(error.localizedDescription)"))
        }
    }

    static func defaultAuthor() -> String? {
        guard let ptr = devcap_default_author() else { return nil }
        defer { devcap_free_string(ptr) }
        return String(cString: ptr)
    }
}
