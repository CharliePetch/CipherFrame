import Foundation
import UniformTypeIdentifiers

enum MIMETypeHelper {
    static func mimeType(for fileExtension: String) -> String {
        let ext = fileExtension.hasPrefix(".") ? String(fileExtension.dropFirst()) : fileExtension
        if let utType = UTType(filenameExtension: ext) {
            return utType.preferredMIMEType ?? "application/octet-stream"
        }
        return "application/octet-stream"
    }

    static func sfSymbolName(for mimeType: String) -> String {
        let lower = mimeType.lowercased()
        if lower.hasPrefix("image/") { return "photo" }
        if lower.hasPrefix("video/") { return "film" }
        if lower.hasPrefix("audio/") { return "music.note" }
        if lower.hasPrefix("text/") { return "doc.text" }
        if lower == "application/pdf" { return "doc.richtext" }
        if lower == "application/zip" || lower == "application/x-gzip" || lower == "application/x-tar" {
            return "doc.zipper"
        }
        if lower.contains("spreadsheet") || lower.contains("excel") { return "tablecells" }
        if lower.contains("presentation") || lower.contains("powerpoint") { return "rectangle.on.rectangle" }
        if lower.contains("document") || lower.contains("word") { return "doc.text" }
        return "doc"
    }

    static func isPreviewable(_ mimeType: String) -> Bool {
        let lower = mimeType.lowercased()
        return lower.hasPrefix("image/") ||
               lower == "application/pdf" ||
               lower.hasPrefix("text/") ||
               lower.hasPrefix("video/") ||
               lower.hasPrefix("audio/")
    }

    static func fileExtension(from filename: String) -> String {
        let ext = (filename as NSString).pathExtension
        return ext.isEmpty ? "" : ".\(ext.lowercased())"
    }
}
