import AppKit
import QuickshotCore

// One live editor owns each retained entry. Persistence runs after committed
// model changes; transient canvas previews and text sheets never reach storage.
final class HistorySession {
    private let factory: () throws -> HistoryStore
    private var repository: HistoryStore?
    private final class EditorReference {
        weak var editor: Editor?
        init(_ editor: Editor) { self.editor = editor }
    }
    private var editors: [UUID: EditorReference] = [:]
    var onChange: (() -> Void)?
    init(factory: @escaping () throws -> HistoryStore = { try HistoryStore() }) { self.factory = factory }
    func store() throws -> HistoryStore {
        if let repository { return repository }
        let next = try factory(); repository = next; return next
    }
    func track(_ editor: Editor) {
        editor.onDocumentChange = { [weak self, weak editor] in if let editor { self?.persist(editor) } }
        editor.retryHistory = { [weak self, weak editor] in if let editor { self?.persist(editor) } }
        persist(editor)
    }
    private func persist(_ editor: Editor) {
        do {
            let repository = try store()
            let record = try editor.historyID.map { try repository.update($0, document: editor.model) } ?? repository.create(editor.model)
            editor.historyID = record.id; editors[record.id] = EditorReference(editor)
            editor.historySaveSucceeded(); onChange?()
        } catch { editor.historySaveFailed((error as? QuickshotError)?.code ?? .historyWriteFailed) }
    }
    func open(_ id: UUID) throws -> Editor {
        if let existing = editors[id]?.editor { return existing }
        let editor = Editor(model: try store().load(id)); editor.historyID = id
        editors[id] = EditorReference(editor)
        editor.onDocumentChange = { [weak self, weak editor] in if let editor { self?.persist(editor) } }
        editor.retryHistory = { [weak self, weak editor] in if let editor { self?.persist(editor) } }
        editor.historySaveSucceeded(); return editor
    }
    func delete(_ id: UUID) throws {
        try store().delete(id)
        editors[id]?.editor?.closeAfterHistoryRemoval(); editors[id] = nil; onChange?()
    }
    func clear() throws {
        try store().clear()
        let retained = editors.values.compactMap(\.editor); editors.removeAll()
        retained.forEach { $0.closeAfterHistoryRemoval() }; onChange?()
    }
    func documents(_ ids: [UUID]) throws -> [Document] {
        try ids.map { id in
            if let model = editors[id]?.editor?.model { return model.snapshot() }
            return try store().load(id)
        }
    }
    func retainExportedSnapshots(_ ids: [UUID], documents: [Document]) {
        for (id, document) in zip(ids, documents) { editors[id]?.editor?.retainExportedSnapshot(document.annotations) }
    }
}
