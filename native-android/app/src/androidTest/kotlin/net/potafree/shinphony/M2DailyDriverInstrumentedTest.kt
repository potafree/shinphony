package net.potafree.shinphony

import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.runBlocking
import net.potafree.shinphony.app.AppDestination
import net.potafree.shinphony.core.models.server.HostKeyTrustResult
import net.potafree.shinphony.core.models.server.KnownHostEntry
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.feature.onboarding.ServerFormState
import net.potafree.shinphony.native.terminalgl.TerminalSurfaceHost
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class M2DailyDriverInstrumentedTest {

    private fun waitUntil(timeoutMs: Long, condition: () -> Boolean): Boolean {
        val deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs)
        val latch = CountDownLatch(1)
        while (System.nanoTime() < deadline) {
            if (condition()) return true
            latch.await(25L, TimeUnit.MILLISECONDS)
        }
        return condition()
    }

    private fun pauseMs(ms: Long) {
        CountDownLatch(1).await(ms, TimeUnit.MILLISECONDS)
    }

    @Test
    fun dailyDriverColdLaunchHomeOnboardingM35PersistentSurfaceSnapshotRenameAndGrace() {
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            // 1. Cold launch MainActivity lands on HomeScreen (AppDestination.HOME).
            scenario.onActivity { activity ->
                assertEquals(AppDestination.HOME, activity.appCoordinator.state.value.destination)
            }

            // 2. Add & save a computer via OnboardingController -> persisted in real DataStoreKeyValueStore
            //    -> appears in HomeController Computers list; editing host triggers M35 invalidation!
            lateinit var savedServerId: String
            scenario.onActivity { activity ->
                val coord = activity.appCoordinator
                coord.openAddComputer()
                assertEquals(AppDestination.ONBOARDING, coord.state.value.destination)

                coord.onboardingController.openManualForm(
                    ServerFormState(
                        name = "K40 Test Host",
                        host = "203.0.113.80",
                        portText = "22",
                        username = "tester",
                        authMethod = SshAuthMethod.PASSWORD,
                        password = "test-password",
                    ),
                )
                val draft = coord.onboardingController.submitForm()
                assertNotNull("Expected valid server form draft", draft)
                savedServerId = draft!!.profile.id
                runBlocking {
                    coord.saveServerDraft(draft)
                    coord.serverPlatformStore.record(savedServerId, ServerPlatform.LINUX)
                    coord.knownHostStore.trust(
                        KnownHostEntry(
                            host = "203.0.113.80",
                            port = 22,
                            keyType = "ssh-ed25519",
                            fingerprintSha256 = "SHA256:k40-m35-fp",
                            trustedAtIso = "2026-12-28T00:00:00Z",
                        ),
                    )
                }
            }

            assertTrue(
                "Saved computer must appear in HomeController Computers list",
                waitUntil(3_000L) {
                    var found = false
                    scenario.onActivity { activity ->
                        found = activity.appCoordinator.homeController.state.value.snapshot.computers
                            .any { it.server.id == savedServerId && it.server.name == "K40 Test Host" }
                    }
                    found
                },
            )

            scenario.onActivity { activity ->
                val coord = activity.appCoordinator
                runBlocking {
                    val existing = coord.serverRepository.get(savedServerId)!!
                    coord.onboardingController.openManualForm(
                        ServerFormState.fromServerProfile(existing).copy(host = "203.0.113.81"),
                    )
                    val editedDraft = coord.onboardingController.submitForm()!!
                    assertTrue(editedDraft.endpointChange.requiresInvalidation)
                    coord.saveServerDraft(editedDraft)

                    assertNull(
                        "M35 must invalidate cached platform on host edit",
                        coord.serverPlatformStore.read(savedServerId),
                    )
                    assertEquals(
                        "M35 must purge old host key on host edit",
                        HostKeyTrustResult.UNKNOWN,
                        coord.knownHostStore.verify("203.0.113.80", 22, "ssh-ed25519", "SHA256:k40-m35-fp"),
                    )
                }
            }

            // 3. Open local/sandbox terminal session from Home -> switches to AppDestination.TERMINAL
            //    -> verifies persistent TerminalSurfaceHost (sameInstance across tab switch!)
            //    + PixelCopy snapshot captured into Home D4 snapshot cache!
            lateinit var initialHost: TerminalSurfaceHost
            lateinit var tab1Id: String
            lateinit var tab2Id: String
            scenario.onActivity { activity ->
                initialHost = activity.terminalHost
                tab1Id = activity.appCoordinator.openLocalSandboxSession(title = "Sandbox One")
                assertEquals(AppDestination.TERMINAL, activity.appCoordinator.state.value.destination)
            }

            assertTrue(
                "Expected initial GL frame on sandbox tab 1",
                waitUntil(5_000L) {
                    var rendered = false
                    scenario.onActivity { activity ->
                        val stats = activity.terminalHost.stats()
                        rendered = stats.framesRendered >= 1L && stats.glErrorCount == 0L
                    }
                    rendered
                },
            )

            scenario.onActivity { activity ->
                tab2Id = activity.appCoordinator.openLocalSandboxSession(title = "Sandbox Two")
                assertSame(
                    "TerminalSurfaceHost must remain the exact same SurfaceView across tab switches",
                    initialHost,
                    activity.terminalHost,
                )
            }

            assertTrue(
                "Expected PixelCopy snapshot for tab1 cached in Home D4 thumbnails",
                waitUntil(5_000L) {
                    var hasSnap = false
                    scenario.onActivity { activity ->
                        val snap = activity.appCoordinator.state.value.snapshots[tab1Id]
                        val thumb = activity.appCoordinator.homeController.state.value.thumbnails[tab1Id]
                        hasSnap = snap != null && snap.widthPx in 1..640 && thumb != null
                    }
                    hasSnap
                },
            )

            // 4. Rename session persistently -> reflected in BOTH OpenSessionRegistry AND SessionCustomTitleStore.
            scenario.onActivity { activity ->
                val coord = activity.appCoordinator
                runBlocking {
                    assertTrue(coord.renameActiveSession("Daily Driver Tab"))
                    val inRegistry = coord.state.value.openRegistry.sessions.first { it.id == tab2Id }
                    assertEquals("Daily Driver Tab", inRegistry.title)
                    assertEquals("Daily Driver Tab", coord.terminalWorkspaceController.state.value.sessionTitle)
                    assertEquals(
                        "Daily Driver Tab",
                        coord.sessionCustomTitleStore.getByKey(inRegistry.serverId, inRegistry.id),
                    )
                }
            }

            // 5. Background grace onActivityStop(isChangingConfigurations = false) pauses TerminalSurfaceHost
            //    immediately (0 draws while paused) and cleans up cleanly.
            var framesAtStop = 0L
            scenario.onActivity { activity ->
                activity.appCoordinator.onActivityStop(isChangingConfigurations = false)
                assertTrue(activity.appCoordinator.state.value.isSurfacePaused)
            }
            // Allow any in-flight GL swap already queued before setPaused(true) to finish.
            pauseMs(100L)
            scenario.onActivity { activity ->
                framesAtStop = activity.terminalHost.stats().framesRendered
                activity.terminalSession.write("dirty-while-paused\r\n".toByteArray(Charsets.UTF_8))
            }
            pauseMs(400L)
            scenario.onActivity { activity ->
                assertEquals(
                    "Paused TerminalSurfaceHost must emit 0 draws while stopped",
                    framesAtStop,
                    activity.terminalHost.stats().framesRendered,
                )
                // Clean up persisted test server so device state stays clean.
                runBlocking {
                    activity.appCoordinator.deleteServer(savedServerId)
                }
                activity.appCoordinator.onActivityStart()
            }
        }
    }
}
