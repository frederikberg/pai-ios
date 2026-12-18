import PAIKit
import SwiftUI

/// Either half of what can sit in the strip: a file this device staged (bytes in hand, maybe
/// still uploading), or one another device already put on the draft — visible here, but with no
/// bytes to preview, since a remote-only attachment's data was never downloaded to this device.
enum ComposerAttachment: Identifiable {
    case staged(StagedAttachment)
    case remote(DraftAttachment)

    var id: String {
        switch self {
        case .staged(let attachment): return attachment.id.uuidString
        case .remote(let attachment): return attachment.id
        }
    }
}

/// The staged-attachment strip above the text field. Every remove affordance is always visible —
/// the web's `X` only appears on hover, which has no touch equivalent, so this deliberately
/// diverges rather than hiding the only way to undo a pick.
struct AttachmentPreviewStrip: View {
    /// The draft the remote rows belong to, which their pictures are read from.
    let draftKey: String
    let attachments: [ComposerAttachment]
    let onRemove: (ComposerAttachment) -> Void
    var onRetry: (ComposerAttachment) -> Void = { _ in }

    @Environment(DraftStore.self) private var drafts
    @State private var showingAll = false

    /// Server rows of this draft that are being read as text right now.
    private var readingCount: Int {
        drafts.draft(for: draftKey).attachments.filter { ImageTextDisplay.isBeingRead($0) }.count
    }

    private var hiddenCount: Int {
        AttachmentListBound.hiddenCount(total: attachments.count, limit: AttachmentListBound.composerVisible)
    }

    /// Any number of files can be attached; the strip draws a few and a "+N" tile opens the rest,
    /// so the composer stays one row tall however many there are.
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 8) {
                ForEach(attachments.prefix(AttachmentListBound.composerVisible)) { attachment in
                    chip(attachment)
                }
                if hiddenCount > 0 {
                    Button {
                        showingAll = true
                    } label: {
                        Text("+\(hiddenCount)")
                            .font(PaiTypography.caption.font)
                            .frame(width: 64, height: 64)
                            .background(PaiPalette.Semantic.raisedSurface)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show all \(attachments.count) attachments")
                    .accessibilityIdentifier("attachment-more")
                }
            }
            .padding(.horizontal, 4)
        }
        .accessibilityIdentifier("attachment-preview-strip")
        // A reading finishes on the server; the composer's own poll is ten seconds apart, so while
        // one is under way the draft is read again every two.
        .task(id: readingCount) {
            while readingCount > 0, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                await drafts.syncFromServer()
            }
        }
        .sheet(isPresented: $showingAll) {
            NavigationStack {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 12, alignment: .top)], spacing: 16) {
                        ForEach(attachments) { attachment in
                            chip(attachment)
                        }
                    }
                    .padding()
                }
                .navigationTitle("Attachments (\(attachments.count))")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showingAll = false }
                    }
                }
            }
        }
        // Removals can bring the count back inside the strip; the sheet has nothing left to list.
        .onChange(of: hiddenCount) { _, hidden in
            if hidden == 0 { showingAll = false }
        }
    }

    private func chip(_ attachment: ComposerAttachment) -> some View {
        AttachmentChip(
            draftKey: draftKey, attachment: attachment, onRemove: { onRemove(attachment) },
            onRetry: { onRetry(attachment) })
    }
}

private struct AttachmentChip: View {
    let draftKey: String
    let attachment: ComposerAttachment
    let onRemove: () -> Void
    let onRetry: () -> Void

    @Environment(DraftStore.self) private var drafts

    /// The server's row of this chip's file, which carries how it will be sent; `nil` while a file
    /// picked here is still uploading.
    private var serverRow: DraftAttachment? {
        let rows = drafts.draft(for: draftKey).attachments
        switch attachment {
        case .staged(let staged):
            guard let remoteId = staged.remoteAttachmentId else { return nil }
            return rows.first { $0.id == remoteId }
        case .remote(let remote):
            return rows.first { $0.id == remote.id } ?? remote
        }
    }

    var body: some View {
        switch attachment {
        case .staged(let staged):
            StagedAttachmentChip(
                draftKey: draftKey, attachment: staged, serverRow: serverRow, onRemove: onRemove, onRetry: onRetry)
        case .remote(let remote):
            RemoteAttachmentChip(draftKey: draftKey, attachment: remote, serverRow: serverRow, onRemove: onRemove)
        }
    }
}

/// How a picture's chip says it goes as text: a band across its foot, and under it the line that
/// the picture goes as a picture after all when the reading found nothing.
private struct ReadingBand: View {
    let mark: ImageTextDisplay.Mark

    var body: some View {
        Text(mark.label)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 2)
            .background(mark.problem == nil ? PaiPalette.primary600 : PaiPalette.amber600)
            .accessibilityIdentifier("attachment-as-text")
    }
}

private struct ReadingProblemLine: View {
    let mark: ImageTextDisplay.Mark?

    var body: some View {
        if let problem = mark?.problem {
            Text(problem)
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.amber600)
                .lineLimit(3)
        }
    }
}

extension FilePreviewTarget {
    /// The viewer for a picture of a composer, with the switch for how it is sent once the server
    /// has its row and OCR can read it.
    fileprivate static func composerPicture(
        data: Data, filename: String, draftKey: String, serverRow: DraftAttachment?
    ) -> FilePreviewTarget {
        var target = FilePreviewTarget(data: data, filename: filename, kind: .image)
        if let serverRow, ImageTextDisplay.isReadable(filename: filename) {
            target.textPanel = .draft(key: draftKey, attachmentID: serverRow.id)
        }
        return target
    }
}

private struct StagedAttachmentChip: View {
    let draftKey: String
    let attachment: StagedAttachment
    let serverRow: DraftAttachment?
    let onRemove: () -> Void
    let onRetry: () -> Void

    /// A failed upload is not a lost file — the bytes are still here and the send carries them
    /// inline. Said out loud anyway, because "this one is only on this phone" is the difference
    /// between a message another device can finish and one it cannot.
    private var uploadNote: (text: String, isProblem: Bool)? {
        switch attachment.uploadState {
        case .uploading: return ("Uploading…", false)
        case .failed: return ("Upload failed — sent inline otherwise", true)
        case .uploaded, .none: return nil
        }
    }

    private var viewLabel: String {
        ImageTextDisplay.mark(for: serverRow) == nil
            ? "View \(attachment.filename)" : "View \(attachment.filename), sent as text"
    }

    private var showsRetry: Bool { attachment.uploadState == .failed }

    @State private var previewTarget: FilePreviewTarget?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ZStack(alignment: .topTrailing) {
                thumbnail
                HStack(spacing: 4) {
                    if showsRetry { retryButton }
                    removeButton
                }
                .offset(x: 6, y: -6)
            }
            ReadingProblemLine(mark: ImageTextDisplay.mark(for: serverRow))
            if let note = uploadNote {
                Text(note.text)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(note.isProblem ? PaiPalette.Semantic.errorText : PaiPalette.Semantic.textMuted)
                    .lineLimit(2)
            }
            if attachment.wasCompressed {
                Text("\(formatFileSize(attachment.originalSize)) → \(formatFileSize(attachment.currentSize))")
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: 120)
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let previewImage = attachment.previewImage {
            // The shared full-screen viewer, shown the bytes that will be sent rather than the
            // thumbnail's own decode.
            Button {
                previewTarget = FilePreviewTarget.composerPicture(
                    data: attachment.data, filename: attachment.filename, draftKey: draftKey, serverRow: serverRow)
            } label: {
                Image(uiImage: previewImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 64, height: 64)
                    .overlay(alignment: .bottom) { readingBand }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(viewLabel)
            .filePreview($previewTarget)
        } else {
            HStack(spacing: 4) {
                Image(systemName: "doc")
                Text(attachment.filename)
                    .font(PaiTypography.caption.font)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(8)
            .frame(width: 120, height: 64, alignment: .leading)
            .background(PaiPalette.Semantic.raisedSurface)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    @ViewBuilder
    private var readingBand: some View {
        if let mark = ImageTextDisplay.mark(for: serverRow) { ReadingBand(mark: mark) }
    }

    private var removeButton: some View {
        Button(action: onRemove) {
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.white, .black.opacity(0.6))
                .font(.system(size: 18))
        }
        .accessibilityLabel("Remove file")
    }

    private var retryButton: some View {
        Button(action: onRetry) {
            Image(systemName: "arrow.clockwise.circle.fill")
                .foregroundStyle(.white, PaiPalette.primary500)
                .font(.system(size: 18))
        }
        .accessibilityLabel("Retry upload")
    }
}

/// A file another device put on this draft. A picture that has landed is fetched and drawn like
/// one picked here, so a paste looks the same whichever device made it; anything else, or a
/// picture that cannot be loaded, shows what the server knows: name and size, plus a glyph
/// marking it as arriving from elsewhere.
private struct RemoteAttachmentChip: View {
    let draftKey: String
    let attachment: DraftAttachment
    let serverRow: DraftAttachment?
    let onRemove: () -> Void

    @Environment(AppEnvironment.self) private var environment
    @State private var picture: SessionInlineImageCache.Entry?
    @State private var previewTarget: FilePreviewTarget?

    private var cacheKey: String { "draft\n\(attachment.id)" }

    /// Only a landed file has bytes on the server to fetch.
    private var drawsPicture: Bool {
        (attachment.state == "stored" || attachment.state == "unclaimed")
            && isImageAttachmentPath(attachment.filename)
    }

    /// `unclaimed` is the backend saying a message has already gone without this file. Drawn
    /// identically to a healthy row, the only thing that ever said so was the chip refusing to
    /// disappear — minutes after the message had sent.
    private var problem: String? {
        guard attachment.needsAttention else { return nil }
        return attachment.state == "unclaimed"
            ? "Last message went without this"
            : "Never reached the server"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ZStack(alignment: .topTrailing) {
                if let picture {
                    Button {
                        previewTarget = FilePreviewTarget.composerPicture(
                            data: picture.data, filename: attachment.filename, draftKey: draftKey,
                            serverRow: serverRow)
                    } label: {
                        Image(uiImage: picture.image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 64, height: 64)
                            .overlay(alignment: .bottom) { readingBand }
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        ImageTextDisplay.mark(for: serverRow) == nil
                            ? "View \(attachment.filename)" : "View \(attachment.filename), sent as text"
                    )
                    .filePreview($previewTarget)
                } else {
                    nameCard
                }

                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.white, .black.opacity(0.6))
                        .font(.system(size: 18))
                }
                .offset(x: 6, y: -6)
                .accessibilityLabel("Remove file")
            }
            ReadingProblemLine(mark: ImageTextDisplay.mark(for: serverRow))
            if let problem {
                Text(problem)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.errorText)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: 120)
        .task(id: drawsPicture ? attachment.id : "") { await loadPicture() }
    }

    @ViewBuilder
    private var readingBand: some View {
        if let mark = ImageTextDisplay.mark(for: serverRow) { ReadingBand(mark: mark) }
    }

    private func loadPicture() async {
        guard drawsPicture, picture == nil else { return }
        if let cached = SessionInlineImageCache.shared.entry(for: cacheKey) {
            picture = cached
            return
        }
        guard let client = environment.connection?.apiClient,
            case .ok(let data, _)? = try? await client.getDraftAttachment(key: draftKey, attachmentId: attachment.id),
            let entry = await SessionInlineImageCache.Entry.decode(data)
        else { return }
        SessionInlineImageCache.shared.insert(entry, for: cacheKey)
        picture = entry
    }

    private var nameCard: some View {
        HStack(spacing: 4) {
            Image(systemName: problem == nil ? "icloud.and.arrow.down" : "exclamationmark.icloud")
            VStack(alignment: .leading, spacing: 0) {
                Text(attachment.filename)
                    .font(PaiTypography.caption.font)
                    .lineLimit(1)
                    .truncationMode(.middle)
                // 0 is "unknown" (a row the server moved back onto the draft), not an empty file.
                if attachment.size > 0 {
                    Text(formatFileSize(attachment.size))
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(PaiPalette.Semantic.textMuted)
                }
            }
        }
        .padding(8)
        .frame(width: 120, height: 64, alignment: .leading)
        .background(PaiPalette.Semantic.raisedSurface)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
