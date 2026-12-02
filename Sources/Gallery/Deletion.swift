import AppKit
import Photos

struct DeletionRequest: Identifiable {
    let id = UUID()
    let items: [MediaItem]
    let source: LibrarySource
    let root: URL
    let generation: UUID

    var title: String {
        let kind = items.allSatisfy { $0.kind == .photo } ? "사진" : items.allSatisfy { $0.kind == .video } ? "영상" : "사진·영상"
        return "\(items.count)개의 \(kind)을 삭제하시겠습니까?"
    }
    var message: String {
        if source == .photos {
            return "사진 보관함에서 삭제합니다. iCloud 사진을 사용 중이면 다른 동기화된 기기에서도 삭제됩니다.\n\n보통 ‘최근 삭제된 항목’에서 30일 동안 복구할 수 있습니다.\n\n\(AppBrand.name)의 별점·분류 기록은 별도 CSV에 7일간 보관합니다."
        }
        return "선택한 원본 파일을 Mac의 휴지통으로 이동합니다. 휴지통을 비우기 전에는 복원할 수 있습니다.\n\n\(AppBrand.name)의 별점·분류 기록은 별도 CSV에 7일간 보관합니다."
    }
}

struct DeletionResult {
    var deleted: Set<UUID> = []
    var error: String?
}

@MainActor
enum MediaDeletion {
    static func perform(_ request: DeletionRequest) async -> DeletionResult {
        if request.source == .photos { return await deletePhotos(request.items) }
        guard request.source == .folder else { return DeletionResult() }
        do {
            // Check every path before submitting any of them to the Finder trash API.
            let urls = try request.items.map { try FileDeletionValidation.url(for: $0, root: request.root) }
            let outcome: (mapping: [URL: URL], error: Error?) = await withCheckedContinuation { continuation in
                NSWorkspace.shared.recycle(urls) { mapping, error in
                    continuation.resume(returning: (mapping, error))
                }
            }
            let recycled = Set(outcome.mapping.keys.map { $0.standardizedFileURL })
            let deleted = Set(zip(request.items, urls).compactMap { item, url in recycled.contains(url.standardizedFileURL) ? item.id : nil })
            if deleted.count == request.items.count { return DeletionResult(deleted: deleted) }
            return DeletionResult(deleted: deleted, error: "\(deleted.count)개를 휴지통으로 이동했고, \(request.items.count - deleted.count)개는 이동하지 못했습니다.\n\(outcome.error?.localizedDescription ?? "파일 접근 권한과 휴지통을 확인해주세요.")")
        } catch {
            return DeletionResult(error: "휴지통으로 이동하지 않았습니다. 목록을 새로고침한 뒤 다시 선택해주세요.\n\(error.localizedDescription)")
        }
    }

    private static func deletePhotos(_ items: [MediaItem]) async -> DeletionResult {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else {
            return DeletionResult(error: "사진 접근 권한이 없어 삭제하지 않았습니다. 사진 연결 설정을 확인해주세요.")
        }
        let identifiers = items.compactMap(\.photoAssetIdentifier)
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        guard identifiers.count == items.count, assets.count == items.count else {
            return DeletionResult(error: "선택한 사진 중 보관함에서 찾을 수 없는 항목이 있어 삭제하지 않았습니다. 다시 선택해주세요.")
        }
        for index in 0..<assets.count where !assets.object(at: index).canPerform(.delete) {
            return DeletionResult(error: "선택한 항목 중 사진 보관함에서 삭제할 수 없는 항목이 있습니다.")
        }
        let outcome: (success: Bool, error: Error?) = await withCheckedContinuation { continuation in
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets)
            } completionHandler: { success, error in
                continuation.resume(returning: (success, error))
            }
        }
        if outcome.success { return DeletionResult(deleted: Set(items.map(\.id))) }
        if let error = outcome.error as NSError?, error.domain == PHPhotosErrorDomain,
           error.code == PHPhotosError.Code.userCancelled.rawValue { return DeletionResult() }
        return DeletionResult(error: "사진 보관함에서 삭제하지 못했습니다.\n\(outcome.error?.localizedDescription ?? "사진 앱의 상태와 접근 권한을 확인해주세요.")")
    }
}
