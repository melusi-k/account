import Testing
@testable import Account

struct AccountAppTests {
    @Test
    func productNameIsStable() {
        #expect(AccountAppMetadata.productName == "account")
    }
}
