package net.stealthsurf.wisp

import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.system.OsConstants
import io.nekohasekai.libbox.*
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.NetworkInterface as JavaNetworkInterface
import java.security.MessageDigest

private fun NetworkCapabilities?.cellularOnly(): Boolean =
    this != null && hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) &&
        !hasTransport(NetworkCapabilities.TRANSPORT_WIFI) && !hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)

internal fun android.content.Context.cellularDefault(): Boolean {
    val manager = getSystemService(ConnectivityManager::class.java)
    return manager.getNetworkCapabilities(manager.activeNetwork).cellularOnly()
}

internal class AndroidTunnel(
    private val vpn: WispVpnService,
    private val excludedPackages: Set<String>,
) : PlatformInterface, AutoCloseable {
    private val connectivity = vpn.getSystemService(ConnectivityManager::class.java)
    private var descriptor: ParcelFileDescriptor? = null
    @Volatile
    private var callback: ConnectivityManager.NetworkCallback? = null

    @Volatile
    private var underlying: Network? = null

    @Suppress("DEPRECATION")
    fun vpnNetwork(): Network? = connectivity.allNetworks.firstOrNull { network ->
        connectivity.getNetworkCapabilities(network)?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true &&
            connectivity.getLinkProperties(network)?.linkAddresses?.any {
                it.address.hostAddress == "172.19.0.1" && it.prefixLength == 30
            } == true
    }

    // A validated connection can return with the same network key after a radio outage.
    val linkChanges = kotlinx.coroutines.flow.MutableStateFlow(0L)

    fun isCellular() = underlying?.let { connectivity.getNetworkCapabilities(it) }.cellularOnly()

    fun isMetered() = underlying?.let { connectivity.getNetworkCapabilities(it) }
        ?.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) != true

    fun networkKey(): String? {
        val network = underlying ?: return null
        val link = connectivity.getLinkProperties(network) ?: return null
        val capabilities = connectivity.getNetworkCapabilities(network) ?: return null
        val gateways = link.routes.filter { it.isDefaultRoute }.mapNotNull { it.gateway?.hostAddress }.sorted()
        val withPrefix = link.linkAddresses.map { address ->
            val bytes = address.address.address
            for (bit in address.prefixLength until bytes.size * 8) {
                val index = bit / 8
                bytes[index] = (bytes[index].toInt() and (1 shl (7 - bit % 8)).inv()).toByte()
            }
            bytes.joinToString("") { "%02x".format(it) } + "/" + address.prefixLength
        }.sorted()
        val identity = listOf(interfaceType(capabilities), link.interfaceName, gateways, withPrefix).joinToString("|")
        return MessageDigest.getInstance("SHA-256").digest(identity.toByteArray()).joinToString("") { "%02x".format(it) }
    }

    override fun openTun(options: TunOptions): Int {
        val builder = vpn.Builder().setSession("Wisp").setMtu(options.mtu)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) builder.setMetered(false)
        options.inet4Address.forEachPrefix { builder.addAddress(it.address(), it.prefix()) }
        options.inet6Address.forEachPrefix { builder.addAddress(it.address(), it.prefix()) }
        options.dnsServerAddress.let { servers ->
            while (servers.hasNext()) builder.addDnsServer(servers.next())
        }
        // Wisp's shared configuration routes both address families through the tunnel.
        builder.addRoute("0.0.0.0", 0).addRoute("::", 0)
        // Android excludes the entire UID before sing-box sees DNS or traffic.
        for (name in excludedPackages) {
            try {
                builder.addDisallowedApplication(name)
            } catch (_: android.content.pm.PackageManager.NameNotFoundException) {
                // A stale preference for an uninstalled app must not break VPN startup.
            }
        }
        underlying?.let { builder.setUnderlyingNetworks(arrayOf(it)) }
        val next = checkNotNull(builder.establish()) { "VPN permission was revoked" }
        descriptor?.close()
        descriptor = next
        // libbox duplicates this descriptor and owns the duplicate.
        return next.fd
    }

    override fun usePlatformAutoDetectInterfaceControl() = true

    override fun autoDetectInterfaceControl(fd: Int) {
        check(vpn.protect(fd)) { "Could not protect the outbound socket" }
    }

    override fun localDNSTransport(): LocalDNSTransport = object : LocalDNSTransport {
        override fun raw() = false
        override fun exchange(ctx: ExchangeContext, message: ByteArray) = error("Expected an address lookup")

        override fun lookup(ctx: ExchangeContext, network: String, domain: String) {
            val current = checkNotNull(underlying) { "No network available for proxy DNS" }
            val addresses = current.getAllByName(domain.trimEnd('.')).filter { address ->
                if (network == "ip4") address is Inet4Address else address is Inet6Address
            }
            ctx.success(addresses.mapNotNull { it.hostAddress?.substringBefore('%') }.joinToString("\n"))
        }
    }

    override fun startDefaultInterfaceMonitor(listener: InterfaceUpdateListener) {
        val handler = Handler(Looper.getMainLooper())
        var lastLink: Triple<Network?, String?, Boolean>? = null
        fun update(preferred: Network? = null, lost: Network? = null) {
            if (callback == null) return
            val candidates = physicalNetworks().filter { it != lost }
            val active = connectivity.activeNetwork
            val chosen = preferred?.takeIf { it in candidates }
                ?: active?.takeIf { it in candidates }
                ?: candidates.maxByOrNull { network ->
                    val caps = connectivity.getNetworkCapabilities(network)
                    (if (caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true) 4 else 0) +
                        (if (caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true ||
                            caps?.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) == true) 2 else 0) +
                        (if (network == underlying) 1 else 0)
                }
            underlying = chosen
            vpn.setUnderlyingNetworks(chosen?.let { arrayOf(it) })
            val name = chosen?.let(connectivity::getLinkProperties)?.interfaceName.orEmpty()
            val index = if (name.isBlank()) -1 else JavaNetworkInterface.getByName(name)?.index ?: -1
            val caps = chosen?.let(connectivity::getNetworkCapabilities)
            val metered = caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) == false
            val link = Triple(chosen, networkKey(), caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true)
            listener.updateDefaultInterface(name, index, metered, false)
            if (lastLink != link) {
                lastLink = link
                linkChanges.value++
            }
        }

        val request = NetworkRequest.Builder()
            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            .build()
        val monitor = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                if (callback === this) update(network.takeIf { Build.VERSION.SDK_INT >= 31 })
            }

            override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
                if (callback === this) update(network.takeIf { Build.VERSION.SDK_INT >= 31 })
            }

            override fun onLinkPropertiesChanged(network: Network, properties: android.net.LinkProperties) {
                if (callback === this) update(network.takeIf { Build.VERSION.SDK_INT >= 31 })
            }

            override fun onLost(network: Network) {
                if (callback === this) update(lost = network)
            }
        }
        callback = monitor
        // Seed DNS before sing-box starts its outbounds. All listener calls are serialized on this handler.
        underlying = connectivity.activeNetwork?.takeIf { it in physicalNetworks() } ?: physicalNetworks().firstOrNull()
        if (Build.VERSION.SDK_INT >= 31) connectivity.registerBestMatchingNetworkCallback(request, monitor, handler)
        else connectivity.registerNetworkCallback(request, monitor, handler)
        handler.post { if (callback === monitor) update(underlying) }
    }

    override fun closeDefaultInterfaceMonitor(listener: InterfaceUpdateListener) = unregisterMonitor()

    private fun unregisterMonitor() {
        val old = callback ?: return
        callback = null
        runCatching { connectivity.unregisterNetworkCallback(old) }
    }

    @Suppress("DEPRECATION")
    private fun physicalNetworks() = connectivity.allNetworks.filter {
        val caps = connectivity.getNetworkCapabilities(it)
        caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) == true &&
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
    }

    override fun getInterfaces(): NetworkInterfaceIterator {
        val interfaces = physicalNetworks().mapNotNull { network ->
            val link = connectivity.getLinkProperties(network) ?: return@mapNotNull null
            val caps = connectivity.getNetworkCapabilities(network) ?: return@mapNotNull null
            val platform = JavaNetworkInterface.getByName(link.interfaceName) ?: return@mapNotNull null
            NetworkInterface().apply {
                name = platform.name
                index = platform.index
                mtu = platform.mtu
                type = interfaceType(caps)
                flags = (if (platform.isUp) OsConstants.IFF_UP or OsConstants.IFF_RUNNING else 0) or
                    (if (platform.isPointToPoint) OsConstants.IFF_POINTOPOINT else 0) or
                    (if (platform.supportsMulticast()) OsConstants.IFF_MULTICAST else 0)
                addresses = stringIterator(link.linkAddresses.mapNotNull { address ->
                    address.address.hostAddress?.substringBefore('%')?.let { "$it/${address.prefixLength}" }
                })
                dnsServer = stringIterator(link.dnsServers.mapNotNull { it.hostAddress })
                gateway = stringIterator(link.routes.filter { it.isDefaultRoute }.mapNotNull { it.gateway?.hostAddress })
                metered = !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
            }
        }.distinctBy { it.index }.iterator()
        return object : NetworkInterfaceIterator {
            override fun hasNext() = interfaces.hasNext()
            override fun next() = interfaces.next()
        }
    }

    private fun interfaceType(caps: NetworkCapabilities) = when {
        caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> Libbox.InterfaceTypeWIFI
        caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> Libbox.InterfaceTypeCellular
        caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> Libbox.InterfaceTypeEthernet
        else -> Libbox.InterfaceTypeOther
    }

    override fun close() {
        unregisterMonitor()
        descriptor?.close()
        descriptor = null
    }

    override fun clearDNSCache() = Unit
    override fun findConnectionOwner(protocol: Int, source: String, sourcePort: Int, destination: String, destinationPort: Int): ConnectionOwner =
        error("Connection owner rules are unavailable")
    override fun underNetworkExtension() = false
    override fun includeAllNetworks() = false
    override fun readWIFIState(): WIFIState? = null
    override fun registerMyInterface(name: String) = Unit
    override fun sendNotification(notification: Notification) = Unit
    override fun cancelNotification(identifier: String, typeID: Int) = Unit
    override fun startNeighborMonitor(listener: NeighborUpdateListener) = Unit
    override fun closeNeighborMonitor(listener: NeighborUpdateListener?) = Unit
    override fun usePlatformShell() = false
    override fun checkPlatformShell() = error("Shell is unavailable")
    override fun openShellSession(user: PlatformUser, command: String, environ: StringIterator, term: String, rows: Int, cols: Int): ShellSession =
        error("Shell is unavailable")
    override fun lookupUser(username: String): PlatformUser = error("Shell is unavailable")
    override fun lookupSFTPServer(): String = error("SFTP is unavailable")
    override fun readSystemSSHHostKey(): String = error("SSH is unavailable")
    override fun tailscaleHostname() = ""
    override fun usePlatformBridge() = false
    override fun createBridge(options: BridgeOptions): BridgeSession = error("Bridging is unavailable")
}

private fun RoutePrefixIterator.forEachPrefix(block: (RoutePrefix) -> Unit) {
    while (hasNext()) block(next())
}

private fun stringIterator(values: List<String>): StringIterator {
    val items = values.iterator()
    return object : StringIterator {
        override fun len() = values.size
        override fun hasNext() = items.hasNext()
        override fun next() = items.next()
    }
}
