package net.potafree.shinphony.core.markdown

internal data class MermaidNode(
    val id: String,
    var label: String = id,
    var shape: MermaidNodeShape = MermaidNodeShape.RECT,
    var hasShape: Boolean = false,
    var styled: Boolean = false,
    var accent: Boolean = false,
    var cluster: Int = -1,
    val classes: MutableList<String> = mutableListOf(),
)

/**
 * Edge endpoints encode node indices (>= 0) or cluster indices as `-(clusterIndex + 1)`.
 */
internal data class MermaidEdge(
    var from: Int = 0,
    var to: Int = 0,
    var style: MermaidStrokeStyle = MermaidStrokeStyle.SOLID,
    var arrowEnd: Boolean = false,
    var arrowStart: Boolean = false,
    var invisible: Boolean = false,
    var label: String = "",
)

internal data class MermaidCluster(
    val id: String,
    var title: String = "",
    val parent: Int = -1,
    var present: Boolean = true,
    val children: MutableList<Int> = mutableListOf(),
    val nodes: MutableList<Int> = mutableListOf(),
)

internal data class MermaidGraph(
    var direction: MermaidDirection = MermaidDirection.TB,
    val nodes: MutableList<MermaidNode> = mutableListOf(),
    val edges: MutableList<MermaidEdge> = mutableListOf(),
    val clusters: MutableList<MermaidCluster> = mutableListOf(),
)

internal sealed interface MermaidParseResult {
    data class Ok(val graph: MermaidGraph) : MermaidParseResult
    data class Unsupported(val diagramType: String, val message: String) : MermaidParseResult
    data class Error(val message: String, val line: Int? = null) : MermaidParseResult
}

/**
 * Pure-JVM Mermaid flowchart/graph parser (1:1 port of iOS `CMermaid/mermaid_parser.cpp`)
 * with strict DoS bounds (`MAX_NODES = 256`, `MAX_EDGES = 512`). Never throws on malformed input.
 */
object MermaidParser {
    const val MAX_SOURCE_CHARS: Int = 262_144
    const val MAX_NODES: Int = 256
    const val MAX_EDGES: Int = 512
    const val MAX_CLUSTERS: Int = 128

    private val UNSUPPORTED_KINDS = setOf(
        "sequenceDiagram", "stateDiagram", "stateDiagram-v2", "classDiagram", "classDiagram-v2",
        "erDiagram", "gantt", "pie", "gitGraph", "mindmap",
        "timeline", "journey", "quadrantChart", "requirementDiagram", "C4Context",
        "C4Container", "C4Component", "C4Dynamic", "C4Deployment", "sankey-beta",
        "xychart-beta", "block-beta", "packet-beta", "kanban", "architecture-beta",
        "radar-beta", "zenuml", "info",
    )

    internal fun parse(source: String, maxNodes: Int = MAX_NODES, maxEdges: Int = MAX_EDGES): MermaidParseResult =
        try {
            ParserSession(source, maxNodes, maxEdges).run()
        } catch (t: Throwable) {
            MermaidParseResult.Error(t.message ?: "parse error")
        }

    private data class Statement(val text: String, val line: Int)

    private class Cursor(val text: String, var pos: Int = 0) {
        val atEnd: Boolean get() = pos >= text.length
        fun peek(offset: Int = 0): Char = if (pos + offset < text.length) text[pos + offset] else '\u0000'
        fun skip() {
            while (pos < text.length && isSpace(text[pos])) pos++
        }
        fun startsWith(prefix: String): Boolean = text.startsWith(prefix, pos)
    }

    private data class ShapeForm(
        val open: String,
        val close: String,
        val shape: MermaidNodeShape,
    )

    private val SHAPE_FORMS = listOf(
        ShapeForm("(((", ")))", MermaidNodeShape.CIRCLE),
        ShapeForm("([", "])", MermaidNodeShape.STADIUM),
        ShapeForm("[[", "]]", MermaidNodeShape.SUBROUTINE),
        ShapeForm("[(", ")]", MermaidNodeShape.CYLINDER),
        ShapeForm("((", "))", MermaidNodeShape.CIRCLE),
        ShapeForm("{{", "}}", MermaidNodeShape.HEXAGON),
        ShapeForm("[", "]", MermaidNodeShape.RECT),
        ShapeForm("(", ")", MermaidNodeShape.ROUNDED),
        ShapeForm("{", "}", MermaidNodeShape.DIAMOND),
        ShapeForm(">", "]", MermaidNodeShape.RECT),
    )

    private fun isSpace(ch: Char): Boolean =
        ch == ' ' || ch == '\t' || ch == '\r' || ch == '\u000C' || ch == '\u000B'

    private fun trimMermaid(s: String): String {
        var a = 0
        var b = s.length
        while (a < b && (isSpace(s[a]) || s[a] == '\n')) a++
        while (b > a && (isSpace(s[b - 1]) || s[b - 1] == '\n')) b--
        return s.substring(a, b)
    }

    private fun isIdChar(ch: Char): Boolean =
        (ch in 'a'..'z') || (ch in 'A'..'Z') || (ch in '0'..'9') || ch == '_' || ch.code >= 0x80

    private fun normalizeLabel(raw: String): String {
        var s = trimMermaid(raw)
        if (s.length >= 2 && s.first() == '"' && s.last() == '"') s = s.substring(1, s.length - 1)
        if (s.length >= 2 && s.first() == '`' && s.last() == '`') s = s.substring(1, s.length - 1)
        val out = StringBuilder(s.length)
        var i = 0
        while (i < s.length) {
            val c = s[i]
            if (c == '<' && i + 2 < s.length && s[i + 1].lowercaseChar() == 'b' && s[i + 2].lowercaseChar() == 'r') {
                var j = i + 3
                while (j < s.length && isSpace(s[j])) j++
                if (j < s.length && s[j] == '/') j++
                if (j < s.length && s[j] == '>') {
                    out.append('\n')
                    i = j + 1
                    continue
                }
            }
            if (c == '\\' && i + 1 < s.length && s[i + 1] == 'n') {
                out.append('\n')
                i += 2
                continue
            }
            out.append(c)
            i++
        }
        return out.toString()
            .split('\n')
            .joinToString("\n") { trimMermaid(it) }
            .let(::trimMermaid)
    }

    private fun firstWord(text: String): Pair<String, Int> {
        var i = 0
        while (i < text.length && !isSpace(text[i])) i++
        return text.substring(0, i) to i
    }

    private class ParserSession(private val src: String, private val maxNodes: Int, private val maxEdges: Int) {
        private val graph = MermaidGraph()
        private val statements = mutableListOf<Statement>()
        private val nodeIndex = HashMap<String, Int>()
        private val stack = ArrayDeque<Int>()
        private val accentClasses = HashSet<String>()
        private val classAssignments = mutableListOf<Pair<String, String>>()
        private val styledIds = mutableListOf<String>()
        private var failure: MermaidParseResult? = null

        fun run(): MermaidParseResult {
            if (src.length > MAX_SOURCE_CHARS) {
                return MermaidParseResult.Error("diagram source is too large")
            }
            splitStatements()
            if (statements.isEmpty()) {
                return MermaidParseResult.Error("empty diagram")
            }
            if (!parseHeader(statements[0])) return failure!!
            var i = 1
            while (i < statements.size) {
                if (!parseStatement(statements[i])) return failure!!
                i++
            }
            if (stack.isNotEmpty()) {
                return fail(statements.last().line, "subgraph without matching 'end'")
            }
            finish()
            return MermaidParseResult.Ok(graph)
        }

        private fun fail(line: Int, message: String): MermaidParseResult {
            val formatted = if (line > 0) "line $line: $message" else message
            val err = MermaidParseResult.Error(formatted, line.takeIf { it > 0 })
            if (failure == null) failure = err
            return err
        }

        private fun failFalse(line: Int, message: String): Boolean {
            fail(line, message)
            return false
        }

        private fun splitStatements() {
            val lines = src.replace("\u0000", "").split('\n')
            var start = 0
            while (start < lines.size && trimMermaid(lines[start]).isEmpty()) start++
            if (start < lines.size && trimMermaid(lines[start]) == "---") {
                var j = start + 1
                while (j < lines.size && trimMermaid(lines[j]) != "---") j++
                if (j < lines.size) start = j + 1
            }
            for (li in start until lines.size) {
                val line = lines[li]
                val piece = StringBuilder()
                var quoted = false
                var i = 0
                while (i < line.length) {
                    val c = line[i]
                    if (c == '"') quoted = !quoted
                    if (!quoted && c == '%' && i + 1 < line.length && line[i + 1] == '%') break
                    if (!quoted && c == ';') {
                        pushStatement(piece.toString(), li + 1)
                        piece.setLength(0)
                        i++
                        continue
                    }
                    piece.append(c)
                    i++
                }
                pushStatement(piece.toString(), li + 1)
            }
        }

        private fun pushStatement(piece: String, line: Int) {
            val trimmed = trimMermaid(piece)
            if (trimmed.isNotEmpty()) statements += Statement(trimmed, line)
        }

        private fun parseHeader(st: Statement): Boolean {
            val (word, end) = firstWord(st.text)
            if (word in UNSUPPORTED_KINDS) {
                failure = MermaidParseResult.Unsupported(word, "unsupported diagram type: $word")
                return false
            }
            if (word != "graph" && word != "flowchart" && word != "flowchart-elk") {
                return failFalse(st.line, "expected 'flowchart' or 'graph', found '$word'")
            }
            val rest = trimMermaid(st.text.substring(end))
            if (rest.isEmpty()) return true
            val (dir, dirEnd) = firstWord(rest)
            graph.direction = when (dir) {
                "TD", "TB" -> MermaidDirection.TB
                "BT" -> MermaidDirection.BT
                "LR" -> MermaidDirection.LR
                "RL" -> MermaidDirection.RL
                else -> return failFalse(st.line, "unknown flowchart direction '$dir'")
            }
            val tail = trimMermaid(rest.substring(dirEnd))
            if (tail.isNotEmpty()) {
                statements.add(1, Statement(tail, st.line))
            }
            return true
        }

        private fun currentCluster(): Int = stack.lastOrNull() ?: -1

        private fun parseStatement(st: Statement): Boolean {
            val t = st.text
            val (word, end) = firstWord(t)
            if (t == "end") {
                if (stack.isEmpty()) return failFalse(st.line, "'end' without an open subgraph")
                stack.removeLast()
                return true
            }
            if (word == "subgraph") return parseSubgraph(st, trimMermaid(t.substring(end)))
            if (word == "direction") return true
            if (word == "classDef") {
                val rest = trimMermaid(t.substring(end))
                val (names, _) = firstWord(rest)
                for (raw in names.split(',')) {
                    val name = trimMermaid(raw)
                    if (name.isNotEmpty() && name != "default") accentClasses += name
                }
                return true
            }
            if (word == "class") {
                val rest = trimMermaid(t.substring(end))
                val (ids, idsEnd) = firstWord(rest)
                val cls = trimMermaid(rest.substring(idsEnd))
                if (ids.isEmpty() || cls.isEmpty()) {
                    return failFalse(st.line, "expected 'class <ids> <className>'")
                }
                for (raw in ids.split(',')) {
                    val id = trimMermaid(raw)
                    if (id.isNotEmpty()) classAssignments += id to cls
                }
                return true
            }
            if (word == "style") {
                val rest = trimMermaid(t.substring(end))
                val (id, _) = firstWord(rest)
                if (id.isNotEmpty()) styledIds += id
                return true
            }
            if (word == "linkStyle" || word == "click" || word == "title" ||
                word.startsWith("accTitle") || word.startsWith("accDescr")
            ) {
                return true
            }
            return parseChain(st)
        }

        private fun parseSubgraph(st: Statement, rest: String): Boolean {
            if (graph.clusters.size >= MAX_CLUSTERS) {
                return failFalse(st.line, "too many subgraphs")
            }
            val parent = currentCluster()
            val id: String
            val title: String
            when {
                rest.isEmpty() -> {
                    id = "subgraph-${graph.clusters.size}"
                    title = ""
                }
                rest.startsWith('"') -> {
                    title = normalizeLabel(rest)
                    id = title
                }
                else -> {
                    var i = 0
                    while (i < rest.length && !isSpace(rest[i]) && rest[i] != '[') i++
                    id = rest.substring(0, i)
                    val after = trimMermaid(rest.substring(i))
                    title = when {
                        after.startsWith('[') -> {
                            val close = after.lastIndexOf(']')
                            if (close <= 0) return failFalse(st.line, "unterminated subgraph title")
                            normalizeLabel(after.substring(1, close))
                        }
                        after.isNotEmpty() -> normalizeLabel(rest)
                        else -> id
                    }
                }
            }
            val index = graph.clusters.size
            val cluster = MermaidCluster(id = id, title = title, parent = parent)
            if (parent >= 0) graph.clusters[parent].children += index
            graph.clusters += cluster
            stack.addLast(index)
            return true
        }

        private fun getOrCreateNode(id: String): Int {
            val existing = nodeIndex[id]
            if (existing != null) {
                val node = graph.nodes[existing]
                if (node.cluster < 0) node.cluster = currentCluster()
                return existing
            }
            val idx = graph.nodes.size
            graph.nodes += MermaidNode(id = id, label = id, cluster = currentCluster())
            nodeIndex[id] = idx
            return idx
        }

        private fun readId(c: Cursor): String {
            val start = c.pos
            while (!c.atEnd) {
                val ch = c.peek()
                if (isIdChar(ch)) {
                    c.pos++
                } else if ((ch == '-' || ch == '.') && c.pos > start && isIdChar(c.peek(1))) {
                    c.pos++
                } else {
                    break
                }
            }
            return c.text.substring(start, c.pos)
        }

        private fun readDelimited(c: Cursor, openChar: Char, close: String, line: Int): String? {
            var q = c.pos
            while (q < c.text.length && isSpace(c.text[q])) q++
            if (q < c.text.length && c.text[q] == '"') {
                val endQuote = c.text.indexOf('"', q + 1)
                if (endQuote < 0) {
                    fail(line, "unterminated quoted label")
                    return null
                }
                var after = endQuote + 1
                while (after < c.text.length && isSpace(c.text[after])) after++
                if (c.text.startsWith(close, after)) {
                    val label = normalizeLabel(c.text.substring(q + 1, endQuote))
                    c.pos = after + close.length
                    return label
                }
            }
            var depth = 0
            var i = c.pos
            while (i < c.text.length) {
                val ch = c.text[i]
                if (depth == 0 && c.text.startsWith(close, i)) {
                    val label = normalizeLabel(c.text.substring(c.pos, i))
                    c.pos = i + close.length
                    return label
                }
                if (ch == openChar) {
                    depth++
                } else if (ch == close[0] && depth > 0) {
                    depth--
                }
                i++
            }
            fail(line, "missing '$close' after node label")
            return null
        }

        private fun readShape(c: Cursor, node: MermaidNode, line: Int): Boolean {
            val save = c.pos
            val probe = Cursor(c.text, c.pos).apply { skip() }
            val first = probe.peek()
            if (first == '>' && probe.pos != c.pos) return true
            if (first != '[' && first != '(' && first != '{' && first != '>') return true
            c.pos = probe.pos
            for (form in SHAPE_FORMS) {
                if (!c.startsWith(form.open)) continue
                c.pos += form.open.length
                var label = readDelimited(c, form.open.last(), form.close, line) ?: return false
                if (form.shape == MermaidNodeShape.RECT && label.length >= 2 &&
                    (label.first() == '/' || label.first() == '\\') &&
                    (label.last() == '/' || label.last() == '\\')
                ) {
                    label = trimMermaid(label.substring(1, label.length - 1))
                }
                node.label = label
                node.shape = form.shape
                node.hasShape = true
                return true
            }
            c.pos = save
            return true
        }

        private fun parseNodeRef(c: Cursor, line: Int): Int? {
            c.skip()
            val id = readId(c)
            if (id.isEmpty()) {
                if (c.atEnd) fail(line, "expected a node id")
                else fail(line, "unexpected '${c.peek()}', expected a node id")
                return null
            }
            if (nodeIndex.size >= maxNodes && !nodeIndex.containsKey(id)) {
                fail(line, "too many nodes (limit $maxNodes)")
                return null
            }
            val index = getOrCreateNode(id)
            if (!readShape(c, graph.nodes[index], line)) return null
            if (c.startsWith(":::")) {
                c.pos += 3
                val cls = readId(c)
                if (cls.isEmpty()) {
                    fail(line, "expected a class name after ':::'")
                    return null
                }
                graph.nodes[index].classes += cls
            }
            return index
        }

        private fun parseGroup(c: Cursor, line: Int): List<Int>? {
            val out = mutableListOf<Int>()
            while (true) {
                val idx = parseNodeRef(c, line) ?: return null
                out += idx
                c.skip()
                if (c.peek() != '&') return out
                c.pos++
            }
        }

        private fun countRun(text: String, from: Int, ch: Char): Int {
            var n = 0
            while (from + n < text.length && text[from + n] == ch) n++
            return n
        }

        /**
         * Returns `1` if an edge was parsed, `0` if none starts here, `-1` on error.
         */
        private fun parseEdge(c: Cursor, line: Int, out: MermaidEdge): Int {
            var q = c.pos
            var startArrow = false
            if (q < c.text.length && c.text[q] == '<') {
                startArrow = true
                q++
            }
            val ch = if (q < c.text.length) c.text[q] else '\u0000'
            var label = ""
            var endArrow = false
            when (ch) {
                '~' -> {
                    val n = countRun(c.text, q, '~')
                    if (n < 3) return 0
                    out.invisible = true
                    q += n
                }
                '-' -> {
                    var dotted = false
                    val n = countRun(c.text, q, '-')
                    if (n >= 2) {
                        q += n
                        if (q < c.text.length && c.text[q] == '>') {
                            endArrow = true
                            q++
                        } else if (n == 2) {
                            val k = c.text.indexOf("--", q)
                            if (k < 0) {
                                fail(line, "unterminated link label")
                                return -1
                            }
                            label = c.text.substring(q, k)
                            q = k
                            val n2 = countRun(c.text, q, '-')
                            q += n2
                            if (q < c.text.length && c.text[q] == '>') {
                                endArrow = true
                                q++
                            } else if (n2 < 3) {
                                fail(line, "expected '-->' or '---' to close the link label")
                                return -1
                            }
                        }
                    } else {
                        if (q + 1 >= c.text.length || c.text[q + 1] != '.') return 0
                        dotted = true
                        q++
                        q += countRun(c.text, q, '.')
                        if (q < c.text.length && c.text[q] == '-') {
                            q++
                            if (q < c.text.length && c.text[q] == '>') {
                                endArrow = true
                                q++
                            }
                        } else {
                            val k = c.text.indexOf(".-", q)
                            if (k < 0) {
                                fail(line, "unterminated dotted link label")
                                return -1
                            }
                            label = c.text.substring(q, k)
                            q = k + 2
                            if (q < c.text.length && c.text[q] == '>') {
                                endArrow = true
                                q++
                            }
                        }
                    }
                    out.style = if (dotted) MermaidStrokeStyle.DASHED else MermaidStrokeStyle.SOLID
                }
                '=' -> {
                    val n = countRun(c.text, q, '=')
                    if (n < 2) return 0
                    q += n
                    if (q < c.text.length && c.text[q] == '>') {
                        endArrow = true
                        q++
                    } else if (n == 2) {
                        val k = c.text.indexOf("==", q)
                        if (k < 0) {
                            fail(line, "unterminated thick link label")
                            return -1
                        }
                        label = c.text.substring(q, k)
                        q = k
                        val n2 = countRun(c.text, q, '=')
                        q += n2
                        if (q < c.text.length && c.text[q] == '>') {
                            endArrow = true
                            q++
                        } else if (n2 < 3) {
                            fail(line, "expected '==>' or '===' to close the link label")
                            return -1
                        }
                    }
                    out.style = MermaidStrokeStyle.THICK
                }
                else -> return 0
            }
            c.pos = q
            c.skip()
            if (c.peek() == '|') {
                val close = c.text.indexOf('|', c.pos + 1)
                if (close < 0) {
                    fail(line, "unterminated '|' link label")
                    return -1
                }
                label = c.text.substring(c.pos + 1, close)
                c.pos = close + 1
            }
            out.label = normalizeLabel(label)
            out.arrowEnd = endArrow
            out.arrowStart = startArrow && endArrow
            return 1
        }

        private fun parseChain(st: Statement): Boolean {
            val c = Cursor(st.text)
            var left = parseGroup(c, st.line) ?: return false
            while (true) {
                c.skip()
                if (c.atEnd) return true
                val proto = MermaidEdge()
                val got = parseEdge(c, st.line, proto)
                if (got < 0) return false
                if (got == 0) return failFalse(st.line, "unexpected '${c.peek()}'")
                c.skip()
                if (c.atEnd) return failFalse(st.line, "link has no target node")
                val right = parseGroup(c, st.line) ?: return false
                for (a in left) {
                    for (b in right) {
                        if (graph.edges.size >= maxEdges) {
                            return failFalse(st.line, "too many links (limit $maxEdges)")
                        }
                        graph.edges += proto.copy(from = a, to = b)
                    }
                }
                left = right
            }
        }

        private fun finish() {
            val clusterById = HashMap<String, Int>()
            for (i in graph.clusters.indices) {
                clusterById.putIfAbsent(graph.clusters[i].id, i)
            }
            val remap = IntArray(graph.nodes.size)
            val kept = mutableListOf<MermaidNode>()
            for (i in graph.nodes.indices) {
                val n = graph.nodes[i]
                val cid = clusterById[n.id]
                if (!n.hasShape && cid != null) {
                    remap[i] = -(cid + 1)
                } else {
                    remap[i] = kept.size
                    kept += n
                }
            }
            graph.nodes.clear()
            graph.nodes.addAll(kept)
            for (e in graph.edges) {
                e.from = remap[e.from]
                e.to = remap[e.to]
            }
            for (i in graph.nodes.indices) {
                val c = graph.nodes[i].cluster
                if (c >= 0) graph.clusters[c].nodes += i
            }
            val populated = BooleanArray(graph.clusters.size)
            for (i in graph.clusters.indices.reversed()) {
                val cl = graph.clusters[i]
                if (cl.nodes.isNotEmpty() || cl.children.any { populated[it] }) {
                    populated[i] = true
                }
            }
            for (i in graph.clusters.indices) {
                if (populated[i]) continue
                val cl = graph.clusters[i]
                cl.present = false
                val ref = -(i + 1)
                val referenced = graph.edges.any { it.from == ref || it.to == ref }
                if (!referenced) continue
                var parent = cl.parent
                while (parent >= 0 && !populated[parent]) parent = graph.clusters[parent].parent
                val idx = graph.nodes.size
                graph.nodes += MermaidNode(
                    id = cl.id,
                    label = cl.title.ifEmpty { cl.id },
                    hasShape = true,
                    cluster = parent,
                )
                if (parent >= 0) graph.clusters[parent].nodes += idx
                for (e in graph.edges) {
                    if (e.from == ref) e.from = idx
                    if (e.to == ref) e.to = idx
                }
            }
            val byId = HashMap<String, Int>(graph.nodes.size * 2)
            for (i in graph.nodes.indices) byId[graph.nodes[i].id] = i
            for ((id, cls) in classAssignments) {
                byId[id]?.let { graph.nodes[it].classes += cls }
            }
            for (id in styledIds) {
                byId[id]?.let { graph.nodes[it].styled = true }
            }
            for (n in graph.nodes) {
                var accent = n.styled || n.classes.any { it in accentClasses }
                if (n.classes.isEmpty() && n.shape == MermaidNodeShape.DIAMOND) accent = true
                n.accent = accent
            }
        }
    }
}
