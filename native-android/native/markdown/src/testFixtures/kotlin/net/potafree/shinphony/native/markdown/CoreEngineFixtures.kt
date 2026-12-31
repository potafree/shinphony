package net.potafree.shinphony.native.markdown

object CoreEngineFixtures {
    private val words = "protocol channel engine parser adaptive glyph renderer viewport widget transport lattice buffer cache scroll gesture daemon shell host stream".split(' ')
    private fun sentence(seed: Int, count: Int) =
        (0 until count).joinToString(" ") { words[(seed * 31 + it * 7) % words.size] } + "."

    fun guideFixture(minimumBytes: Int): String = buildString {
        append("# Architecture Guide\n\n")
        var index = 0
        while (length < minimumBytes) {
            append("## Section $index: Incremental parser\n\n")
            repeat(3) { paragraph ->
                append(sentence(index + paragraph, 12))
                append(" With **bold**, `code` and a [link](https://example.com/$index).\n\n")
            }
            append("| Component | Latency (ms) | Memory (MB) | Notes |\n|---|---|---|---|\n")
            repeat(6) { row -> append("| parser-$row | ${row * 71 % 500} | ${row * 53 % 400} | ${sentence(row + index, 6)} |\n") }
            append("\n- ${sentence(index, 8)}\n- ${sentence(index + 1, 8)}\n  - ${sentence(index + 2, 5)}\n")
            append("- [x] ${sentence(index + 3, 8)}\n\n")
            append("> [!NOTE]\n> ${sentence(index, 9)}\n\n")
            append("```swift\n")
            repeat(6) { line -> append("func step_$line(input: Int) -> Int { return input * ${line * 13 % 90} }\n") }
            append("```\n\n")
            index++
        }
    }

    fun denseFixture(minimumBytes: Int): String {
        val section = """
            ## Section __N__

            Paragraph with **bold**, *italic*, ~~strike~~, `code`, a [link](https://example.com/path?q=1&r=2) and an
            image ![alt](img.png). It also carries entities &amp; &mdash; and CJK 你好世界 plus emoji 👋.

            > [!NOTE]
            > Callout body with `inline` code.

            - [x] done item
            - [ ] open item
              1. nested one
              2. nested two

            | Name | Count | Share |
            |:-----|------:|:-----:|
            | alpha | 1 | 10% |
            | beta | 22 | 20% |

            ```mermaid
            graph TD
              A --> B
            ```

            ---

        """.trimIndent()
        return buildString {
            var bytes = 0
            var index = 0
            while (bytes < minimumBytes) {
                val next = section.replace("__N__", index++.toString())
                append(next)
                bytes += next.toByteArray().size
            }
        }
    }

    fun flowchart(count: Int): String = buildString {
        append("flowchart TD\n")
        val shapes = listOf("[" to "]", "(" to ")", "{" to "}", "([" to "])", "[[" to "]]",
            "[(" to ")]", "{{" to "}}", "((" to "))")
        for (group in 0 until count step 20) {
            val open = group / 20 % 3 != 2
            if (open) append("subgraph g$group [Stage ${group / 20}]\n")
            for (i in group until minOf(group + 20, count)) {
                val shape = shapes[i % shapes.size]
                append("  n$i${shape.first}Step $i handles input${shape.second}\n")
            }
            if (open) append("end\n")
        }
        repeat(count) { i ->
            if (i + 1 < count && i % 20 != 19) append("n$i --> n${i + 1}\n")
            if (i + 3 < count && i % 4 == 0 && i % 20 <= 16) append("n$i -->|path $i| n${i + 3}\n")
            if (i + 21 < count && i % 6 == 0 && (i + 21) % 20 < 8) append("n$i -.-> n${i + 21}\n")
            if (i % 20 == 19) append("n$i ==>|retry| n${i - 6}\n")
        }
        append("classDef hot fill:#f96\nclass n3,n7 hot\n")
    }

    fun messages(count: Int): String = buildString {
        repeat(count) { append("<hc from=\"worker\" reach=\"reply\">message $it &amp; 字</hc>\n") }
    }

    fun malformed(count: Int): String = "<hc ".repeat(count)
}
