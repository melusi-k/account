import SwiftData
import SwiftUI

/// Custom category management (AC-011). Starters are fixed; customs can be added,
/// renamed and deleted. Deletion requires its active commitments to be explicitly
/// reassigned first; there is no silent migration to a default category.
struct CategoryManagementView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var categories: [CategoryRecord]
    @Query private var commitments: [CommitmentRecord]

    @State private var newCategoryName = ""
    @State private var renameTarget: CategoryRecord? = nil
    @State private var renameText = ""
    @State private var deleteSimpleTarget: CategoryRecord? = nil
    @State private var deleteReassignTarget: CategoryRecord? = nil
    @State private var reassignmentTargetID: UUID? = nil
    @State private var actionErrorMessage: String? = nil

    private var starterCategories: [CategoryRecord] {
        categories
            .filter { $0.kindRawValue == "starter" }
            .sorted { lhs, rhs in
                let lhsIndex = lhs.canonicalKey.flatMap { StarterCategories.order.firstIndex(of: $0) } ?? .max
                let rhsIndex = rhs.canonicalKey.flatMap { StarterCategories.order.firstIndex(of: $0) } ?? .max
                if lhsIndex != rhsIndex { return lhsIndex < rhsIndex }
                return lhs.id.uuidString < rhs.id.uuidString
            }
    }

    private var customCategories: [CategoryRecord] {
        categories
            .filter { $0.kindRawValue == "custom" }
            .sorted { $0.name.compare($1.name, options: [.caseInsensitive]) == .orderedAscending }
    }

    private func activeCount(for category: CategoryRecord) -> Int {
        commitments.filter { $0.categoryID == category.id && $0.effectiveEndDateISO == nil }.count
    }

    var body: some View {
        List {
            Section("Starter categories") {
                ForEach(starterCategories) { category in
                    LabeledContent {
                        Text("\(activeCount(for: category)) active")
                            .foregroundStyle(.secondary)
                    } label: {
                        Text(category.name)
                    }
                }
            }

            Section("Your categories") {
                ForEach(customCategories) { category in
                    LabeledContent {
                        Text("\(activeCount(for: category)) active")
                            .foregroundStyle(.secondary)
                    } label: {
                        Text(category.name)
                    }
                    .swipeActions {
                        Button("Rename") {
                            renameTarget = category
                            renameText = category.name
                        }
                        .tint(.blue)
                        Button("Delete", role: .destructive) {
                            if activeCount(for: category) == 0 {
                                deleteSimpleTarget = category
                            } else {
                                reassignmentTargetID = nil
                                deleteReassignTarget = category
                            }
                        }
                    }
                }
                HStack {
                    TextField("New category name", text: $newCategoryName)
                    Button("Add") {
                        addCategory()
                    }
                    .disabled(newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .navigationTitle("Categories")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    dismiss()
                }
            }
        }
        .alert("Rename category", isPresented: Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )) {
            TextField("Category name", text: $renameText)
            Button("Rename") {
                rename()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Completed monthly accounts keep the name recorded at the time.")
        }
        .alert("Delete this category?", isPresented: Binding(
            get: { deleteSimpleTarget != nil },
            set: { if !$0 { deleteSimpleTarget = nil } }
        )) {
            Button("Delete", role: .destructive) {
                deleteCategory()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Completed monthly accounts keep the category name recorded at the time.")
        }
        .sheet(isPresented: Binding(
            get: { deleteReassignTarget != nil },
            set: { if !$0 { deleteReassignTarget = nil } }
        )) {
            reassignmentSheet
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { actionErrorMessage != nil },
            set: { if !$0 { actionErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionErrorMessage ?? "")
        }
    }

    private var reassignmentSheet: some View {
        NavigationStack {
            Form {
                if let target = deleteReassignTarget {
                    Section {
                        Picker("Move active commitments to", selection: $reassignmentTargetID) {
                            Text("Choose a category").tag(UUID?.none)
                            ForEach(categories.filter { $0.id != target.id }) { option in
                                Text(option.name).tag(UUID?.some(option.id))
                            }
                        }
                    } footer: {
                        Text("\(activeCount(for: target)) active commitment(s) use \(target.name). Reassign them before deleting; nothing is moved silently.")
                    }
                }
            }
            .navigationTitle("Reassign to delete")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        deleteReassignTarget = nil
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Reassign and delete") {
                        reassignAndDelete()
                    }
                    .disabled(reassignmentTargetID == nil)
                }
            }
        }
    }

    private func addCategory() {
        do {
            try CommitmentManagement.createCustomCategory(name: newCategoryName, in: modelContext)
            newCategoryName = ""
        } catch {
            actionErrorMessage = "The category could not be added. Try again. (\(error.localizedDescription))"
        }
    }

    private func rename() {
        guard let target = renameTarget else { return }
        do {
            try CommitmentManagement.renameCategory(id: target.id, to: renameText, in: modelContext)
            renameTarget = nil
        } catch {
            actionErrorMessage = "The category could not be renamed. Try again. (\(error.localizedDescription))"
        }
    }

    private func deleteCategory() {
        guard let target = deleteSimpleTarget else { return }
        do {
            try AccountPersistenceOperations.deleteCategory(id: target.id, in: modelContext)
            deleteSimpleTarget = nil
        } catch {
            actionErrorMessage = "The category could not be deleted. Try again. (\(error.localizedDescription))"
        }
    }

    private func reassignAndDelete() {
        guard let target = deleteReassignTarget, let destination = reassignmentTargetID else { return }
        do {
            _ = try CommitmentManagement.reassignActiveCommitments(
                fromCategoryID: target.id,
                toCategoryID: destination,
                in: modelContext
            )
            try AccountPersistenceOperations.deleteCategory(id: target.id, in: modelContext)
            deleteReassignTarget = nil
        } catch {
            actionErrorMessage = "The category could not be deleted. The reassignment may have completed; check the list. (\(error.localizedDescription))"
        }
    }
}
