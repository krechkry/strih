// Ported from TrialPill in Bombocut/Home/Onboarding.swift (iOS 1.3.2): on Home, how much of the free week is left
// (tap to buy); after the week, a card that says so with Buy and Restore purchase.
package cz.krechler.bombocut.home

import android.app.Activity
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.HourglassBottom
import androidx.compose.material.icons.filled.HourglassEmpty
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import cz.krechler.bombocut.app.Purchases
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.app.locp

@Composable
fun TrialPill() {
    val access by Purchases.access.collectAsState()
    val price by Purchases.price.collectAsState()
    val busy by Purchases.busy.collectAsState()
    val activity = LocalContext.current as? Activity
    var show by remember { mutableStateOf(false) }
    val priceText = price ?: Purchases.priceText()
    val shape = RoundedCornerShape(14.dp)
    when {
        access is Purchases.Access.Trial -> {
            val d = Purchases.daysLeft
            Row(
                Modifier.fillMaxWidth().background(Theme.panel, shape).clickable { show = true }
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Icon(Icons.Filled.HourglassEmpty, null, tint = Theme.accent, modifier = Modifier.size(20.dp))
                Text(if (d == 1) loc("Free trial: 1 day left") else locp("Free trial: %lld days left", d),
                     color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp, modifier = Modifier.weight(1f))
                Text(locf("Buy for %@", priceText), color = Color.Black, fontWeight = FontWeight.Black, fontSize = 15.sp,
                     modifier = Modifier.background(Theme.accent, RoundedCornerShape(50)).padding(horizontal = 12.dp, vertical = 7.dp))
            }
            if (show) Dialog({ show = false }, DialogProperties(usePlatformDefaultWidth = false)) {
                androidx.compose.foundation.layout.Box(Modifier.fillMaxSize()) { Paywall(PaywallMode.buy, close = { show = false }) }
            }
        }
        access == Purchases.Access.Expired -> Column(
            Modifier.fillMaxWidth().background(Theme.panel, shape).padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Filled.HourglassBottom, null, tint = Theme.accent, modifier = Modifier.size(20.dp))
                Text(loc("Your 7 free days are over"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 15.sp)
            }
            Text(loc("Tap a project to export it as it is. Buy BOMBOCUT once to keep editing."),
                 color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                TextButton({ activity?.let { Purchases.buy(it) } }, enabled = !busy,
                           modifier = Modifier.height(38.dp).background(Theme.accent, RoundedCornerShape(50))) {
                    Text(locf("Buy for %@", priceText), color = Color.Black, fontWeight = FontWeight.Black, fontSize = 15.sp)
                }
                TextButton({ Purchases.restore() }, enabled = !busy) {
                    Text(loc("Restore purchase"), color = Color.White.copy(alpha = 0.8f), fontWeight = FontWeight.Bold, fontSize = 13.sp)
                }
                Spacer(Modifier.weight(1f))
            }
        }
        else -> {}
    }
}
