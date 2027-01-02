// What BOMBOCUT makes of Google Play's answers and of the free week: no Play and no phone in here, so every case is
// tested (PurchaseRulesTest).
package cz.krechler.bombocut.app

/** One line of Play's list, as far as it matters here. `paid` is false while a payment is still pending. */
data class StoreItem(val products: List<String>, val paid: Boolean)

object PurchaseRules {
    const val trialMs = Purchases.trialDays * 24L * 60 * 60 * 1000

    fun paid(items: List<StoreItem>): Boolean = items.any { it.paid && Purchases.fullID in it.products }

    /**
     * Owned after Play was asked for everything this account owns.
     * - Paid for: yes.
     * - Not in the list (the money went back, or it is another account) or not paid yet: no, whatever the phone remembers.
     * - No real answer: what the phone remembers stays. That is every error (`ok` false), an empty list while the phone is
     *   offline, and an empty list asked for before something happened that it can't know about (`current` false: bought meanwhile).
     */
    fun owned(before: Boolean, ok: Boolean, items: List<StoreItem>, online: Boolean, current: Boolean): Boolean = when {
        !ok -> before
        paid(items) -> true
        online && current -> false
        else -> before
    }

    /** What the app opens with: bought, or where the free week stands (`trialStart` 0 = never started). */
    fun access(owned: Boolean, trialStart: Long, now: Long): Purchases.Access = when {
        owned -> Purchases.Access.Owned
        trialStart == 0L -> Purchases.Access.New
        now < trialStart + trialMs -> Purchases.Access.Trial(trialStart + trialMs)
        else -> Purchases.Access.Expired
    }
}
