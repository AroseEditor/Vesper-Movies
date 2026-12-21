package com.vyse.player.exoplayer

import android.net.Uri
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.cronet.CronetDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import okhttp3.Dns
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.dnsoverhttps.DnsOverHttps
import java.net.Inet4Address
import java.net.InetAddress
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

internal object EncryptedDns {
  private const val TAG = "EncryptedDns"

  @Volatile var url: String = ""

  private var builtFor: String? = null
  private var client: OkHttpClient? = null

  @Synchronized
  fun client(): OkHttpClient? {
    val u = url
    if (u.isEmpty()) return null
    if (u == builtFor) return client
    builtFor = u
    client = runCatching { build(u) }
      .onFailure { Log.w(TAG, "can't use $u: ${it.message}") }
      .getOrNull()
    return client
  }

  private fun build(u: String): OkHttpClient {
    val toServer = OkHttpClient.Builder()
      .dns(OnceBySystem())
      .connectTimeout(5, TimeUnit.SECONDS)
      .readTimeout(5, TimeUnit.SECONDS)
      .callTimeout(6, TimeUnit.SECONDS)
      .build()
    val doh = DnsOverHttps.Builder()
      .client(toServer)
      .url(u.toHttpUrl())
      .includeIPv6(true)
      .build()
    val agent = System.getProperty("http.agent")
    return toServer.newBuilder()
      .dns(ServerThenSystem(doh))
      .connectTimeout(15, TimeUnit.SECONDS)
      .readTimeout(10, TimeUnit.SECONDS)
      .callTimeout(0, TimeUnit.SECONDS)
      .followRedirects(true)
      .followSslRedirects(true)
      .addInterceptor { chain ->
        val rq = chain.request()
        if (agent.isNullOrEmpty() || rq.header("User-Agent") != null) {
          chain.proceed(rq)
        } else {
          chain.proceed(runCatching { rq.newBuilder().header("User-Agent", agent).build() }.getOrDefault(rq))
        }
      }
      .build()
  }

  fun isLocalName(host: String): Boolean {
    val h = host.lowercase()
    if (!h.contains('.')) return true
    return LOCAL_ENDINGS.any { h.endsWith(it) }
  }

  private val LOCAL_ENDINGS = listOf(
    ".local", ".lan", ".home", ".internal", ".intranet", ".localdomain", ".localhost", ".home.arpa", ".corp", ".private"
  )

  private class ServerThenSystem(private val server: Dns) : Dns {
    @Volatile private var downUntil = 0L
    private val answers = ConcurrentHashMap<String, Pair<Long, List<InetAddress>>>()

    override fun lookup(hostname: String): List<InetAddress> {
      val now = System.currentTimeMillis()
      if (isLocalName(hostname) || now < downUntil) return Dns.SYSTEM.lookup(hostname)
      answers[hostname]?.let { (until, list) -> if (until > now) return list }
      val answer = try {
        server.lookup(hostname)
      } catch (e: Exception) {
        if (e.cause != null) downUntil = now + 30_000
        emptyList()
      }
      val usable = answer
        .filterNot { it.isAnyLocalAddress || it.isLoopbackAddress }
        .sortedBy { if (it is Inet4Address) 0 else 1 }
      if (usable.isEmpty()) return Dns.SYSTEM.lookup(hostname)
      answers[hostname] = (now + 120_000) to usable
      return usable
    }
  }

  private class OnceBySystem : Dns {
    @Volatile private var known: Pair<String, List<InetAddress>>? = null

    override fun lookup(hostname: String): List<InetAddress> {
      known?.let { (host, list) -> if (host == hostname) return list }
      return Dns.SYSTEM.lookup(hostname).also { if (it.isNotEmpty()) known = hostname to it }
    }
  }
}

@OptIn(UnstableApi::class)
internal class EncryptedDnsHttpFactory(private val inner: HttpDataSource.Factory) : HttpDataSource.Factory {

  @Volatile private var routed: HttpDataSource.Factory? = null
  private var properties: Map<String, String> = emptyMap()
  private var builtWith: OkHttpClient? = null
  private var direct: OkHttpDataSource.Factory? = null
  private var streams: OkHttpDataSource.Factory? = null

  val label: String
    get() = when {
      routed != null -> "OkHttp, encrypted DNS"
      inner is DirectFileHttpFactory -> inner.label
      inner is CronetDataSource.Factory -> "Cronet"
      else -> "HTTP/1.1"
    }

  fun useFor(uri: String, isLive: Boolean) {
    (inner as? DirectFileHttpFactory)?.useFor(uri, isLive)
    val client = if (fromItsHost(uri)) EncryptedDns.client() else null
    routed = client?.let { factoryFor(it, DirectFileHttpFactory.isDirectFile(uri, isLive)) }
  }

  @Synchronized
  private fun factoryFor(client: OkHttpClient, directFile: Boolean): HttpDataSource.Factory {
    if (client !== builtWith) {
      builtWith = client
      direct = OkHttpDataSource.Factory(client.newBuilder().protocols(listOf(Protocol.HTTP_1_1)).build())
      streams = OkHttpDataSource.Factory(client)
    }
    val f = if (directFile) direct!! else streams!!
    f.setDefaultRequestProperties(properties)
    return f
  }

  override fun createDataSource(): HttpDataSource = routed?.createDataSource() ?: inner.createDataSource()

  @Synchronized
  override fun setDefaultRequestProperties(defaultRequestProperties: Map<String, String>): HttpDataSource.Factory {
    properties = defaultRequestProperties
    inner.setDefaultRequestProperties(defaultRequestProperties)
    direct?.setDefaultRequestProperties(defaultRequestProperties)
    streams?.setDefaultRequestProperties(defaultRequestProperties)
    return this
  }

  companion object {
    private val LOCAL_HOSTS = setOf("127.0.0.1", "localhost", "::1", "[::1]")

    fun fromItsHost(uri: String): Boolean {
      val parsed = runCatching { Uri.parse(uri) }.getOrNull() ?: return false
      val scheme = parsed.scheme?.lowercase() ?: return false
      if (scheme != "http" && scheme != "https") return false
      val host = parsed.host?.lowercase() ?: return false
      return host !in LOCAL_HOSTS
    }
  }
}
