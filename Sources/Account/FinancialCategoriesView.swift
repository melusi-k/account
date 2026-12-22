import SwiftData
import SwiftUI

/// FIN-04 (issue #79): the financial categories screen, reached from Settings. Every default is
/// editable here: rename, archive, restore and reorder. A category that anything depends on is
/// archived rather than deleted, and a default is never deleted at all, so no historical label is
/// ever lost.
struct FinancialCategoriesView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: [
        SortDescriptor(\FinancialCategoryRecord.sortOrder),
        SortDescriptor(\FinancialCategoryRecord.name)
    ])
    private var categories: [FinancialCategoryRecord]

    @State private var showingAdd = false
    @State private var renaming: FinancialCategoryRecord?
    @State private var renameText = ""
    @State private var errorMessage: String?

    var body: some View {
        List {
            ForEach(groups) { group in
                Section {
                    ForEach(group.categories) { category in
                        row(category)
                    }
                    .onMove { offsets, destination in
                        move(group: group, from: offsets, to: destination)
                    }
                    .onDelete { offsets in
                        delete(group: group, offsets: offsets)
                    }
                } header: {
                    Text(group.title)
                }
            }
            if !archivedCategories.isEmpty {
                Section {
                    ForEach(archivedCategories) { category in
                        row(category)
                    }
                    .onDelete { offsets in
                        deleteArchived(offsets: offsets)
                    }
                } header: {
                    Text("Archived")
                } footer: {
                    Text("An archived category keeps the labels and reporting of everything that already used it, and is not offered for new budgets or transactions.")
                }
            }
        }
        .navigationTitle("Financial categories")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                EditButton()
                Button {
                    showingAdd = true
                } label: {
                    Label("Add category", systemImage: "plus")
                }
            }
        }
        .onAppear {
            try? FinancialCategoryManagement.seedDefaultsIfNeeded(in: modelContext)
        }
        .sheet(isPresented: $showingAdd) {
            AddFinancialCategoryView()
        }
        .alert("Rename category", isPresented: renamePresented) {
            TextField("Name", text: $renameText)
            Button("Save") { commitRename() }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .alert("Category not changed", isPresented: errorPresented) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: Rows

    private func row(_ category: FinancialCategoryRecord) -> some View {
        HStack {
            Text(category.name)
            Spacer()
            if category.isArchived {
                Text("Archived")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if category.isArchived {
                Button("Restore") { restore(category) }
                    .tint(.accentColor)
            } else {
                Button("Archive") { archive(category) }
                    .tint(.orange)
            }
            Button("Rename") { beginRename(category) }
                .tint(.blue)
        }
    }

    // MARK: Grouping

    private struct CategoryGroup: Identifiable {
        var kind: FinancialCategoryKind
        var nature: FinancialCategoryExpenseNature?
        var title: String
        var categories: [FinancialCategoryRecord]

        var id: String { "\(kind.rawValue)-\(nature?.rawValue ?? "all")" }
    }

    private var activeCategories: [FinancialCategoryRecord] {
        categories.filter { !$0.isArchived }
    }

    private var archivedCategories: [FinancialCategoryRecord] {
        categories.filter(\.isArchived)
    }

    private var groups: [CategoryGroup] {
        var result: [CategoryGroup] = []
        let income = activeCategories.filter { $0.kindRawValue == FinancialCategoryKind.income.rawValue }
        if !income.isEmpty {
            result.append(CategoryGroup(kind: .income, nature: nil, title: "Income", categories: income))
        }
        for nature in FinancialCategoryExpenseNature.allCases {
            let members = activeCategories.filter { category in
                category.kindRawValue == FinancialCategoryKind.expense.rawValue
                    && (category.expenseNature ?? .variable) == nature
            }
            if !members.isEmpty {
                result.append(CategoryGroup(
                    kind: .expense,
                    nature: nature,
                    title: nature == .fixed ? "Fixed obligations" : "Variable spending",
                    categories: members
                ))
            }
        }
        let savings = activeCategories.filter { $0.kindRawValue == FinancialCategoryKind.savings.rawValue }
        if !savings.isEmpty {
            result.append(CategoryGroup(kind: .savings, nature: nil, title: "Savings", categories: savings))
        }
        return result
    }

    // MARK: Bindings

    private var renamePresented: Binding<Bool> {
        Binding(
            get: { renaming != nil },
            set: { isPresented in if !isPresented { renaming = nil } }
        )
    }

    private var errorPresented: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { isPresented in if !isPresented { errorMessage = nil } }
        )
    }

    // MARK: Actions

    private func beginRename(_ category: FinancialCategoryRecord) {
        renameText = category.name
        renaming = category
    }

    private func commitRename() {
        guard let target = renaming else { return }
        do {
            try FinancialCategoryManagement.rename(id: target.id, to: renameText, in: modelContext)
            renaming = nil
        } catch {
            errorMessage = message(for: error)
        }
    }

    private func archive(_ category: FinancialCategoryRecord) {
        do {
            try FinancialCategoryManagement.archive(id: category.id, in: modelContext)
        } catch {
            errorMessage = message(for: error)
        }
    }

    private func restore(_ category: FinancialCategoryRecord) {
        do {
            try FinancialCategoryManagement.restore(id: category.id, in: modelContext)
        } catch {
            errorMessage = message(for: error)
        }
    }

    private func move(group: CategoryGroup, from offsets: IndexSet, to destination: Int) {
        var ids = group.categories.map(\.id)
        ids.move(fromOffsets: offsets, toOffset: destination)
        do {
            try FinancialCategoryManagement.reorder(ids, in: modelContext)
        } catch {
            errorMessage = message(for: error)
        }
    }

    private func delete(group: CategoryGroup, offsets: IndexSet) {
        let ids = offsets.map { group.categories[$0].id }
        remove(ids)
    }

    private func deleteArchived(offsets: IndexSet) {
        remove(offsets.map { archivedCategories[$0].id })
    }

    private func remove(_ ids: [UUID]) {
        for id in ids {
            do {
                let usage = try FinancialCategoryUsage.current(for: id, in: modelContext)
                try FinancialCategoryManagement.delete(id: id, in: modelContext, usage: usage)
            } catch {
                errorMessage = message(for: error)
            }
        }
    }

    private func message(for error: Error) -> String {
        if let categoryError = error as? FinancialCategoryError {
            return categoryError.message
        }
        return error.localizedDescription
    }
}

/// Creating a category: a name, a type, and for spending whether it is a fixed obligation or
/// variable spending.
struct AddFinancialCategoryView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var kind: FinancialCategoryKind = .expense
    @State private var nature: FinancialCategoryExpenseNature = .variable
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                }
                Section {
                    Picker("Type", selection: $kind) {
                        Text("Spending").tag(FinancialCategoryKind.expense)
                        Text("Income").tag(FinancialCategoryKind.income)
                        Text("Savings").tag(FinancialCategoryKind.savings)
                    }
                    if kind == .expense {
                        Picker("Spending type", selection: $nature) {
                            Text("Fixed obligation").tag(FinancialCategoryExpenseNature.fixed)
                            Text("Variable").tag(FinancialCategoryExpenseNature.variable)
                        }
                    }
                } footer: {
                    Text("A spending category can label spending and a budget line. An income category can label income. A savings category can label a contribution toward a savings goal.")
                }
            }
            .navigationTitle("New category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .alert("Category not added", isPresented: errorPresented) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private var errorPresented: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { isPresented in if !isPresented { errorMessage = nil } }
        )
    }

    private func save() {
        do {
            try FinancialCategoryManagement.create(
                kind: kind,
                name: name,
                nature: kind == .expense ? nature : nil,
                in: modelContext
            )
            dismiss()
        } catch {
            if let categoryError = error as? FinancialCategoryError {
                errorMessage = categoryError.message
            } else {
                errorMessage = error.localizedDescription
            }
        }
    }
}

extension FinancialCategoryError {
    /// Plain-language text for the category screen. Never mentions storage or types.
    var message: String {
        switch self {
        case .nameRequired:
            return "Give the category a name."
        case .nameTooLong(let maximum):
            return "Keep the name to \(maximum) characters or fewer."
        case .duplicateName(let name):
            return "A category called \"\(name)\" already exists for this type."
        case .categoryNotFound:
            return "That category is no longer there."
        case .unknownKind:
            return "That category has a type this version does not know."
        case .invalidUse:
            return "That category cannot be used there."
        case .categoryArchived:
            return "That category is archived. Restore it before using it."
        case .categoryInUse:
            return "Budgets or transactions use this category, so it can be archived but not deleted."
        case .defaultCategoryIsArchiveOnly:
            return "A default category can be archived instead of deleted."
        case .categoriesFromDifferentGroups:
            return "Categories can only be reordered inside their own group."
        case .unsavedChangesMustBeSaved:
            return "Save your changes first."
        case .unknownColorToken:
            return "That colour is not one of the colours a category can use."
        case .unknownSymbolName:
            return "That symbol is not one of the symbols a category can use."
        case .summaryTooLong(let maximum):
            return "Keep the summary to \(maximum) characters or fewer."
        }
    }
}
