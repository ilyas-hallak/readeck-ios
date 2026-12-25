import CoreData

extension ArticleURLEntity {
    /// Entries from before they were bound to an account belong to whoever is signed in.
    static func ownedPredicate(account: String?) -> NSPredicate {
        guard let account else { return NSPredicate(format: "account == nil") }
        return NSPredicate(format: "account == nil OR account == %@", account)
    }
}
