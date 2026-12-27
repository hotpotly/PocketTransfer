import AppKit
import Foundation
import OsmoticCore

extension AppModel {
    var canDeleteOriginals: Bool {
        screen == .library && workspace == .files && !deletionBusy && transfer == nil && transferTask == nil
            && !choosingDestination && !loadingMore && !switchingWorkspace && !sessionInControl
            && !linkLost && !recovering && !reconnecting && previewFile == nil
            && (cardVolume != nil || session != nil)
    }

    func requestDeleteOriginals(_ selected: [CameraFile]) {
        guard canDeleteOriginals, !selected.isEmpty else { return }
        let volume = cardVolume
        let sourceSession = session
        let generation = connectGeneration
        let sourceName = isCard ? cardName : (target?.name ?? String(localized: "Camera"))
        deletionBusy = true
        pendingArrivalImport = nil
        arrivalImportActive = false
        Task {
            do {
                let cardPlan: CardDeletionPlan?
                if let volume {
                    cardPlan = try await Task.detached(priority: .userInitiated) {
                        try CardDeletion.prepare(selected, on: volume)
                    }.value
                } else {
                    try MediaDeletion.validate(selected, against: files)
                    cardPlan = nil
                }
                guard deletionSourceMatches(volume, sourceSession, generation) else {
                    deletionBusy = false
                    return
                }
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = String(localized: "Delete \(selected.count) originals from \(sourceName)?")
                let names = selected.prefix(8).map(\.name).joined(separator: "\n")
                let extra = selected.count > 8 ? "\n…" : ""
                let missing = selected.filter { !isDownloaded($0) }.count
                let warning =
                    missing > 0 ? "\n" + String(localized: "\(missing) selected originals are not marked as imported.") : ""
                let count =
                    cardPlan.map { "\n" + String(localized: "\($0.fileCount) files including companions will be removed.") } ?? ""
                alert.informativeText =
                    String(
                        localized:
                            "This permanently deletes the selected originals and their companion files from the camera or card. It cannot be undone. Copies already exported to your Mac stay untouched."
                    )
                    + warning + count + "\n\n" + names + extra
                alert.addButton(withTitle: String(localized: "Cancel"))
                let delete = alert.addButton(withTitle: String(localized: "Delete Originals"))
                delete.hasDestructiveAction = true
                let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
                    guard let self else { return }
                    guard response == .alertSecondButtonReturn,
                        self.deletionSourceMatches(volume, sourceSession, generation)
                    else {
                        self.deletionBusy = false
                        if self.linkLost { self.linkGaveUp = true }
                        return
                    }
                    self.performDeletion(
                        selected, cardPlan: cardPlan, volume: volume, session: sourceSession, generation: generation)
                }
                if let window = NSApp.keyWindow ?? NSApp.mainWindow {
                    alert.beginSheetModal(for: window, completionHandler: completion)
                } else {
                    completion(alert.runModal())
                }
            } catch {
                deletionBusy = false
                showDeletionMessage(error.localizedDescription)
            }
        }
    }

    private func deletionSourceMatches(_ volume: URL?, _ sourceSession: CameraSession?, _ generation: Int) -> Bool {
        screen == .library && connectGeneration == generation && cardVolume == volume && session === sourceSession
            && transfer == nil && !linkLost && !recovering && !switchingWorkspace
    }

    private func performDeletion(
        _ selected: [CameraFile], cardPlan: CardDeletionPlan?, volume: URL?,
        session sourceSession: CameraSession?, generation: Int
    ) {
        deletionInProgress = true
        Task {
            let activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled], reason: "Deleting camera originals")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            let result: MediaDeletionResult
            if let cardPlan {
                result = await Task.detached(priority: .userInitiated) { CardDeletion.execute(cardPlan) }.value
            } else if let sourceSession {
                result = await sourceSession.deleteOriginals(selected)
            } else {
                deletionBusy = false
                deletionInProgress = false
                return
            }
            deletionBusy = false
            deletionInProgress = false
            if cardVolume == volume, session === sourceSession, connectGeneration == generation {
                let removed = Set(
                    files.filter { result.deletedIDs.contains($0.id) || result.removedPaths.contains($0.path) }.map(\.id))
                files.removeAll { removed.contains($0.id) }
                selection.subtract(removed)
                for id in removed { thumbCache.removeObject(forKey: id as NSString) }
                if let cursor, removed.contains(cursor) { self.cursor = nil }
                if let volume,
                    let values = try? volume.resourceValues(forKeys: [.volumeAvailableCapacityKey])
                {
                    cardFreeBytes = values.volumeAvailableCapacity ?? cardFreeBytes
                }
            }
            if result.failure != nil, volume == nil, session === sourceSession { await disconnect(keepSummary: true) }
            if let failure = result.failure {
                let progress = String(localized: "\(result.deletedIDs.count) of \(selected.count) originals confirmed deleted.")
                let partial =
                    result.removedPaths.isEmpty
                    ? "" : "\n" + String(localized: "\(result.removedPaths.count) source files removed, including companions.")
                showDeletionMessage(progress + partial + "\n\n" + failure)
            } else {
                lastTransferSummary = TransferSummary(
                    ok: true, text: String(localized: "Deleted \(result.deletedIDs.count) originals."))
            }
        }
    }

    private func showDeletionMessage(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Deletion Result")
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "OK"))
        if let window = NSApp.keyWindow ?? NSApp.mainWindow { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }
}
