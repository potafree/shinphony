package net.potafree.shinphony.native.markdown

import net.potafree.shinphony.core.hcformat.KotlinHcMessageBackend
import net.potafree.shinphony.core.markdown.*
import org.junit.Assert.*
import org.junit.Test

class CoreEngineBenchmarkTest {
    // Shared CI runners can have CPU scheduling jitter even without concurrent Gradle tasks.
    private val budgetMultiplier = if (System.getenv("CI") == "true") 2.5 else 1.0

    @Test fun fixturesMatchSwiftSpeedTestsByteForByte() {
        for ((source, expected) in listOf(
            CoreEngineFixtures.guideFixture(150 * 1024) to "96f431adfcf3c8c320a5b8daae9bd0c8fec8aa4eed4e59b15248fa30250ba8b6",
            CoreEngineFixtures.denseFixture(150 * 1024) to "a460eea955ef0dba7a9321ea65a8cf7c2339dd51b75cee786e62542bb109a414",
            CoreEngineFixtures.flowchart(120) to "5fb7c0a636e2465d2838e3273a4c88534d6ba3ab90738bb16d661b3fd6f6f5cb",
            CoreEngineFixtures.flowchart(600) to "7050ddfff0d8f0f816fd04e4e8c7f1b48927467c32c06ab418f1277359808721",
        )) {
            val digest = java.security.MessageDigest.getInstance("SHA-256").digest(source.toByteArray())
            assertEquals(expected, digest.joinToString("") { "%02x".format(it) })
        }
    }

    @Test fun markdownBudget() {
        for ((name, fixture, budget) in listOf(
            Triple("guide", CoreEngineFixtures.guideFixture(150 * 1024), 4.0),
            Triple("dense", CoreEngineFixtures.denseFixture(150 * 1024), 8.0),
        )) {
            val bytes = fixture.toByteArray().size
            assertTrue(bytes >= 150 * 1024)
            val (kotlin, native) = compare(20, false,
                { KotlinMarkdownParserBackend.parse(fixture).blocks.isNotEmpty() },
                { NativeMarkdownBackend.parse(fixture).blocks.isNotEmpty() },
            )
            val effectiveBudget = budget * budgetMultiplier
            println("CORE_BENCH: markdown_$name bytes=$bytes kotlin_mean_ms=$kotlin native_mean_ms=$native budget_ms=$effectiveBudget")
            assertTrue("$name native mean $native ms exceeds $effectiveBudget ms", native <= effectiveBudget)
        }
    }

    @Test fun mermaidBudget() {
        for ((nodes, runs, budget) in listOf(Triple(120, 31, 3.0), Triple(600, 15, 10.0))) {
            val fixture = CoreEngineFixtures.flowchart(nodes)
            val options = MermaidLayoutOptions()
            if (nodes == 600) assertTrue(KotlinMermaidLayoutBackend.layout(fixture, options) is MermaidResult.ParseError)
            val (kotlin, native) = compare(runs, true,
                { (KotlinMermaidLayoutBackend.layoutWithSharedLimits(fixture, options) as MermaidResult.Success).drawList.nodeCount == nodes },
                { (NativeMermaidBackend.layout(fixture, options) as MermaidResult.Success).drawList.nodeCount == nodes },
            )
            val effectiveBudget = budget * budgetMultiplier
            println("CORE_BENCH: mermaid_$nodes kotlin_median_ms=$kotlin native_median_ms=$native budget_ms=$effectiveBudget")
            assertTrue("$nodes native median $native ms exceeds $effectiveBudget ms", native <= effectiveBudget)
        }
    }

    @Test fun hcScanBudget() {
        val source = CoreEngineFixtures.messages(5000).toByteArray()
        val (kotlin, native) = compare(20, false,
            { KotlinHcMessageBackend.scanStats(source)[5] == 5000 },
            { NativeHcMessageBackend.scanStats(source)[5] == 5000 },
        )
        println("CORE_BENCH: hc_5000 bytes=${source.size} kotlin_mean_ms=$kotlin native_mean_ms=$native")
        val malformed = CoreEngineFixtures.malformed(50_000).toByteArray()
        val stats = NativeHcMessageBackend.scanStats(malformed)
        val (kotlinStress, nativeStress) = compare(20, false,
            { KotlinHcMessageBackend.scanStats(malformed)[7] <= 4 * malformed.size },
            { NativeHcMessageBackend.scanStats(malformed)[7] <= 4 * malformed.size },
        )
        println("CORE_BENCH: hc_bounded bytes=${malformed.size} scanned=${stats[6]} work_units=${stats[7]} kotlin_mean_ms=$kotlinStress native_mean_ms=$nativeStress")
        assertEquals(malformed.size, stats[6])
        assertTrue(stats[7] <= 4 * malformed.size)
    }

    private fun compare(runs: Int, median: Boolean, kotlin: () -> Boolean, native: () -> Boolean): Pair<Double, Double> {
        repeat(20) {
            assertTrue(kotlin())
            assertTrue(native())
        }
        val before = DoubleArray(runs)
        val after = DoubleArray(runs)
        repeat(runs) { i ->
            // Alternate order to distribute GC/thermal effects across both engines.
            if (i % 2 == 0) {
                before[i] = sample(kotlin)
                after[i] = sample(native)
            } else {
                after[i] = sample(native)
                before[i] = sample(kotlin)
            }
        }
        fun aggregate(values: DoubleArray) = if (median) values.sorted()[runs / 2] else values.average()
        return aggregate(before) to aggregate(after)
    }

    private fun sample(run: () -> Boolean): Double {
        val start = System.nanoTime()
        val valid = run()
        val elapsed = System.nanoTime() - start
        assertTrue(valid)
        return elapsed / 1e6
    }
}
