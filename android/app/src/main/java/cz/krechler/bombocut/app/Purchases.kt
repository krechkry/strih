// Ported from Bombocut/App/Purchases.swift (iOS ad3827a) on Google Play Billing. Same deal: 7 days with every
// tool, then one purchase (cz.krechler.bombocut.full, a one-time product) or the projects can still be exported
// as they are. Play has free trials only for subscriptions, so the trial start is kept on the phone, in the
// preferences "purchases": the only file Android Backup saves (res/xml/backup_rules.xml), so a reinstall on the same
// Google account doesn't start a new week. What counts as bought is decided in PurchaseRules.
package cz.krechler.bombocut.app

import android.app.Activity
import android.content.Context
import android.content.SharedPreferences
import com.android.billingclient.api.AcknowledgePurchaseParams
import com.android.billingclient.api.BillingClient
import com.android.billingclient.api.BillingClientStateListener
import com.android.billingclient.api.BillingFlowParams
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.PendingPurchasesParams
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.android.billingclient.api.PurchasesUpdatedListener
import com.android.billingclient.api.QueryProductDetailsParams
import com.android.billingclient.api.QueryPurchasesParams
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

object Purchases {
    const val fullID = "cz.krechler.bombocut.full"
    const val trialDays = 7
    private const val dayMs = 24L * 60 * 60 * 1000

    sealed class Access {
        data object Checking : Access()
        /** Never started the trial. */
        data object New : Access()
        data class Trial(val endsMs: Long) : Access()
        data object Expired : Access()
        data object Owned : Access()
    }

    private val _access = MutableStateFlow<Access>(Access.Checking)
    val access: StateFlow<Access> = _access
    private val _price = MutableStateFlow<String?>(null)
    val price: StateFlow<String?> = _price
    val busy = MutableStateFlow(false)
    val error = MutableStateFlow<String?>(null)

    private lateinit var prefs: SharedPreferences
    private var online: () -> Boolean = { false }
    /** How many times something was bought here: an answer asked for before that doesn't count against it. */
    private val bought = java.util.concurrent.atomic.AtomicInteger()
    private var client: BillingClient? = null
    private var full: ProductDetails? = null
    /** CI and debug builds: the paywall stays out of the way unless asked for (iOS: Skip in Xcode builds). */
    var debugUnlocked = false

    val unlocked: Boolean get() = when (_access.value) {
        Access.Owned, is Access.Trial, Access.Checking -> true
        Access.New, Access.Expired -> false
    }

    val daysLeft: Int get() {
        val a = _access.value as? Access.Trial ?: return 0
        return maxOf(1, ((a.endsMs - System.currentTimeMillis() + dayMs - 1) / dayMs).toInt())
    }

    fun priceText(): String = _price.value ?: "\$9.99"

    fun init(context: Context) {
        prefs = context.getSharedPreferences("purchases", Context.MODE_PRIVATE)
        val cm = context.applicationContext.getSystemService(android.net.ConnectivityManager::class.java)
        online = { runCatching { cm.getNetworkCapabilities(cm.activeNetwork)?.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true }.getOrDefault(false) }
        reload()
        val c = BillingClient.newBuilder(context.applicationContext)
            .setListener(PurchasesUpdatedListener { r, list -> updated(r, list) })
            .enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build())
            .enableAutoServiceReconnection()
            .build()
        client = c
        c.startConnection(object : BillingClientStateListener {
            override fun onBillingSetupFinished(result: BillingResult) {
                if (result.responseCode == BillingClient.BillingResponseCode.OK) { loadProduct(); refresh() }
            }
            override fun onBillingServiceDisconnected() {}
        })
    }

    /** From what the phone remembers. */
    private fun reload() {
        _access.value = PurchaseRules.access(debugUnlocked || prefs.getBoolean("owned", false), prefs.getLong("trialStart", 0L), System.currentTimeMillis())
    }

    /** The trial week starts now (nothing is bought). */
    fun startTrial() {
        if (prefs.getLong("trialStart", 0L) == 0L) prefs.edit().putLong("trialStart", System.currentTimeMillis()).apply()
        reload()
    }

    /** A day passed while the app was open. */
    fun recheck() { if (_access.value is Access.Trial || _access.value == Access.Expired) reload() }

    private fun loadProduct() {
        val c = client ?: return
        val params = QueryProductDetailsParams.newBuilder().setProductList(listOf(
            QueryProductDetailsParams.Product.newBuilder().setProductId(fullID).setProductType(BillingClient.ProductType.INAPP).build()
        )).build()
        c.queryProductDetailsAsync(params) { _, result ->
            full = result.productDetailsList.firstOrNull()
            full?.oneTimePurchaseOfferDetails?.formattedPrice?.let { _price.value = it }
        }
    }

    /** Owned on Google Play (a purchase on this account, also after a reinstall or on another phone), or not any more (the
     *  money went back). Without a real answer nothing changes. */
    fun refresh() {
        val c = client ?: return
        if (full == null) loadProduct()   // the store wasn't reachable when the app started
        val asked = bought.get()
        c.queryPurchasesAsync(QueryPurchasesParams.newBuilder().setProductType(BillingClient.ProductType.INAPP).build()) { r, list ->
            val ok = r.responseCode == BillingClient.BillingResponseCode.OK
            if (ok) acknowledge(list)
            // never in the middle of an export: it is asked again next time
            set(PurchaseRules.owned(prefs.getBoolean("owned", false), ok, items(list), online(), current = asked == bought.get() && !Exporting.on))
        }
    }

    fun buy(activity: Activity) {
        val c = client; val p = full
        if (c == null || p == null) { loadProduct(); error.value = loc("The store isn't reachable right now. Try again in a moment."); return }
        busy.value = true
        val params = BillingFlowParams.newBuilder().setProductDetailsParamsList(listOf(
            BillingFlowParams.ProductDetailsParams.newBuilder().setProductDetails(p).build()
        )).build()
        val r = c.launchBillingFlow(activity, params)
        if (r.responseCode != BillingClient.BillingResponseCode.OK) busy.value = false
    }

    fun restore() { refresh() }

    private fun updated(r: BillingResult, list: List<Purchase>?) {
        busy.value = false
        when (r.responseCode) {
            BillingClient.BillingResponseCode.OK -> {
                acknowledge(list ?: emptyList())
                // a payment that is still pending isn't here yet: Play tells when it is
                if (PurchaseRules.paid(items(list ?: emptyList()))) { bought.incrementAndGet(); set(true) }
            }
            BillingClient.BillingResponseCode.ITEM_ALREADY_OWNED -> refresh()
            BillingClient.BillingResponseCode.USER_CANCELED -> {}
            else -> error.value = r.debugMessage.ifEmpty { loc("The purchase didn't go through.") }
        }
    }

    private fun items(list: List<Purchase>) = list.map { StoreItem(it.products, it.purchaseState == Purchase.PurchaseState.PURCHASED) }

    /** Tells Play the purchase arrived (without it the money goes back after three days). */
    private fun acknowledge(list: List<Purchase>) {
        list.filter { fullID in it.products && it.purchaseState == Purchase.PurchaseState.PURCHASED && !it.isAcknowledged }.forEach {
            client?.acknowledgePurchase(AcknowledgePurchaseParams.newBuilder().setPurchaseToken(it.purchaseToken).build()) {}
        }
    }

    private fun set(owned: Boolean) {
        if (owned == prefs.getBoolean("owned", false)) return
        prefs.edit().putBoolean("owned", owned).apply()
        reload()
    }
}
