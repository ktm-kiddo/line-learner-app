import AppKit
import SwiftUI

/// The progress screen for "Share Script with Audio": gathering the audio, packing it into
/// one file, then where it was saved.
struct PackageExportView: View {
    @Environment(AppModel.self) private var model
    let export: AppModel.PackageExport

    var body: some View {
        VStack(spacing: 18) {
            icon
            VStack(spacing: 6) {
                Text(headline).font(.title3.bold()).multilineTextAlignment(.center)
                Text(detail).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if export.isWorking {
                VStack(spacing: 6) {
                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                    HStack {
                        Text(stepLabel)
                        Spacer()
                        Text(bytesLabel).monospacedDigit()
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
            buttons
        }
        .padding(28)
        .frame(width: 440)
        .interactiveDismissDisabled(export.isWorking)
    }

    // MARK: Parts

    @ViewBuilder private var icon: some View {
        switch export.stage {
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 54)).foregroundStyle(Theme.go)
                .symbolEffect(.bounce, options: .nonRepeating)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 50)).foregroundStyle(Theme.warning)
        default:
            Image(systemName: "shippingbox.fill")
                .font(.system(size: 50))
                .foregroundStyle(LinearGradient(colors: [Theme.color(forIndex: 0), Theme.color(forIndex: 3)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .symbolEffect(.pulse, options: .repeating)
        }
    }

    private var headline: String {
        switch export.stage {
        case .gathering, .compressing: "Packing “\(export.title)”"
        case .done: "Ready to share"
        case .failed: "Couldn't save the package"
        }
    }

    private var detail: String {
        switch export.stage {
        case .gathering, .compressing:
            return "The script and \(counted(export.files, "audio file")) go into one file, so the other Mac plays every line without rendering it again."
        case let .done(lines, total, size):
            let bytes = fileSize(size)
            return lines < total
                ? "Saved (\(bytes)) with \(lines) of \(total) lines of audio. The other \(total - lines) will be rendered when they're played on the other Mac; run Prepare Audio first to include them."
                : "“\(export.destination.lastPathComponent)” (\(bytes)) has the script and all \(lines) lines of audio."
        case let .failed(message):
            return message
        }
    }

    private var stepLabel: String {
        if case .gathering = export.stage { return "Step 1 of 2 · Gathering audio" }
        return "Step 2 of 2 · Packing"
    }

    private var bytesLabel: String {
        let f = fileSize
        return export.total > 0 ? "\(f(export.done)) of \(f(export.total))" : ""
    }

    /// Gathering is quick (copies are clones), packing writes every byte again: weight them to match.
    private var fraction: Double {
        let part = export.total > 0 ? Double(export.done) / Double(export.total) : 0
        if case .gathering = export.stage { return 0.1 * part }
        return 0.1 + 0.9 * part
    }

    @ViewBuilder private var buttons: some View {
        switch export.stage {
        case .gathering, .compressing:
            Button("Cancel") { model.cancelPackageExport() }
                .keyboardShortcut(.cancelAction)
        case .done:
            HStack {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([export.destination]) }
                Button("Done") { model.packageExport = nil }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        case .failed:
            Button("Close") { model.packageExport = nil }
                .keyboardShortcut(.defaultAction)
        }
    }
}
