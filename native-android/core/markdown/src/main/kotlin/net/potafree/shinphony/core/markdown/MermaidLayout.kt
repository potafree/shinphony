package net.potafree.shinphony.core.markdown

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Pure-JVM Sugiyama Mermaid flowchart layout & draw-list emitter (1:1 port of iOS `CMermaid`).
 * Performs cycle breaking, longest-path layering with dummy vertices, barycenter crossing
 * reduction, coordinate assignment, cluster separation, and flat immutable [MermaidDrawList] emission.
 */
object KotlinMermaidLayoutBackend : MermaidLayoutBackend {

    override fun layout(
        source: String,
        options: MermaidLayoutOptions,
    ): MermaidResult = layoutParsed(MermaidParser.parse(source), options)

    /** Same Kotlin engine with CMermaid's node/edge caps for comparative benchmarks. */
    fun layoutWithSharedLimits(source: String, options: MermaidLayoutOptions): MermaidResult =
        layoutParsed(MermaidParser.parse(source, maxNodes = 5000, maxEdges = 20000), options)

    private fun layoutParsed(parsed: MermaidParseResult, options: MermaidLayoutOptions): MermaidResult {
        val graph = when (parsed) {
            is MermaidParseResult.Ok -> parsed.graph
            is MermaidParseResult.Unsupported ->
                return MermaidResult.UnsupportedDiagram(parsed.diagramType, parsed.message)
            is MermaidParseResult.Error ->
                return MermaidResult.ParseError(parsed.message, parsed.line)
        }
        val resolved = resolveOptions(options)
        val computed = LayoutBuilder(graph, resolved).run()
        val drawList = Emitter(graph, computed, resolved).run()
        return MermaidResult.Success(drawList)
    }

    private data class ResolvedOptions(
        val measurer: MermaidTextMeasurer?,
        val fontSize: Float,
        val edgeLabelFontSize: Float,
        val titleFontSize: Float,
        val nodePaddingX: Float,
        val nodePaddingY: Float,
        val rankGap: Float,
        val nodeGap: Float,
        val maxLabelWidth: Float,
        val padding: Float,
        val scale: Float,
    ) {
        val edgeLabelPadX: Float get() = 6f * scale
        val edgeLabelPadY: Float get() = 3f * scale
    }

    private fun clampOpt(value: Float, fallback: Float, maxValue: Float): Float =
        if (!value.isFinite() || value <= 0f) fallback else min(value, maxValue)

    private fun finiteOr(v: Float, fallback: Float): Float = if (v.isFinite()) v else fallback

    private fun resolveOptions(o: MermaidLayoutOptions): ResolvedOptions {
        val fontSize = clampOpt(o.fontSize, 14f, 256f)
        val edgeFont = clampOpt(o.edgeLabelFontSize, fontSize * 12f / 14f, 256f)
        return ResolvedOptions(
            measurer = o.measurer,
            fontSize = fontSize,
            edgeLabelFontSize = edgeFont,
            titleFontSize = edgeFont,
            nodePaddingX = clampOpt(o.nodePaddingX, 12f, 512f),
            nodePaddingY = clampOpt(o.nodePaddingY, 8f, 512f),
            rankGap = clampOpt(o.rankGap, 44f, 2048f),
            nodeGap = clampOpt(o.nodeGap, 28f, 2048f),
            maxLabelWidth = clampOpt(o.maxLabelWidth, 200f, 8192f),
            padding = clampOpt(o.padding, 8f, 2048f),
            scale = fontSize / 14f,
        )
    }

    private fun isWideCodePoint(cp: Int): Boolean =
        (cp in 0x1100..0x115F) || (cp in 0x2E80..0xA4CF) || (cp in 0xAC00..0xD7A3) ||
            (cp in 0xF900..0xFAFF) || (cp in 0xFE30..0xFE4F) || (cp in 0xFF00..0xFF60) ||
            (cp in 0xFFE0..0xFFE6) || (cp in 0x1F300..0x1FAFF) || (cp in 0x20000..0x3FFFD)

    private fun estimateText(text: String, fontSize: Float, maxWidth: Float): MermaidTextMetrics {
        val lineHeight = fontSize * 1.3f
        var widest = 0f
        var width = 0f
        var widthAtSpace = 0f
        var lines = 1
        var hasSpace = false
        var i = 0
        while (i < text.length) {
            val cp = text.codePointAt(i)
            i += Character.charCount(cp)
            if (cp == '\n'.code) {
                widest = max(widest, width)
                width = 0f
                hasSpace = false
                lines++
                continue
            }
            val advance = when {
                cp < 0x80 -> fontSize * 0.58f
                isWideCodePoint(cp) -> fontSize
                else -> fontSize * 0.62f
            }
            if (maxWidth > 0f && width > 0f && width + advance > maxWidth) {
                lines++
                if (hasSpace && cp != ' '.code) {
                    widest = max(widest, widthAtSpace)
                    width = max(0f, width - widthAtSpace - fontSize * 0.58f)
                } else {
                    widest = max(widest, width)
                    width = 0f
                }
                hasSpace = false
                if (cp == ' '.code) continue
            }
            if (cp == ' '.code) {
                hasSpace = true
                widthAtSpace = width
            }
            width += advance
        }
        widest = max(widest, width)
        if (maxWidth > 0f && widest > maxWidth) widest = maxWidth
        return MermaidTextMetrics(width = widest, height = lines * lineHeight, lineCount = lines)
    }

    private fun measureText(o: ResolvedOptions, text: String, fontSize: Float, maxWidth: Float): MermaidTextMetrics {
        val limit = 16_384f
        val custom = o.measurer
        if (custom != null) {
            val m = runCatching { custom.measure(text, fontSize, maxWidth) }.getOrNull()
            if (m != null && m.width.isFinite() && m.height.isFinite() && m.width >= 0f && m.height >= 0f) {
                return MermaidTextMetrics(
                    width = min(m.width, limit),
                    height = min(m.height, limit),
                    lineCount = max(1, m.lineCount),
                )
            }
        }
        return estimateText(text, fontSize, maxWidth)
    }

    private data class NodeBox(
        var cx: Float = 0f,
        var cy: Float = 0f,
        var w: Float = 0f,
        var h: Float = 0f,
        var textW: Float = 0f,
        var textH: Float = 0f,
    )

    private data class ClusterBox(
        var x: Float = 0f,
        var y: Float = 0f,
        var w: Float = 0f,
        var h: Float = 0f,
        var titleW: Float = 0f,
        var titleH: Float = 0f,
    )

    private data class EdgeRoute(
        var drawn: Boolean = false,
        var selfLoop: Boolean = false,
        var from: Int = 0,
        var to: Int = 0,
        val waypoints: MutableList<MermaidPoint> = mutableListOf(),
        var hasLabel: Boolean = false,
        var labelCx: Float = 0f,
        var labelCy: Float = 0f,
        var labelW: Float = 0f,
        var labelH: Float = 0f,
    )

    private data class ComputedLayout(
        val direction: MermaidDirection,
        val nodes: List<NodeBox>,
        val clusters: List<ClusterBox>,
        val edges: List<EdgeRoute>,
        val selfLoopSize: Float,
    )

    private data class PathEntry(val key: Float, val id: Int)

    private fun comparePaths(a: List<PathEntry>, b: List<PathEntry>): Int {
        val n = min(a.size, b.size)
        for (i in 0 until n) {
            if (a[i].key != b[i].key) return a[i].key.compareTo(b[i].key)
            if (a[i].id != b[i].id) return a[i].id.compareTo(b[i].id)
        }
        return a.size.compareTo(b.size)
    }

    private class LayoutBuilder(
        private val g: MermaidGraph,
        private val o: ResolvedOptions,
    ) {
        private val vertical = g.direction == MermaidDirection.TB || g.direction == MermaidDirection.BT
        private val selfLoopSize = 22f * o.scale
        private val pad = 10f * o.scale

        private val nodeBoxes = MutableList(g.nodes.size) { NodeBox() }
        private val clusterBoxes = MutableList(g.clusters.size) { ClusterBox() }
        private val edgeRoutes = MutableList(g.edges.size) { EdgeRoute() }

        private data class Vertex(
            var layer: Int = 0,
            var b: Float = 0f,
            var d: Float = 0f,
            var rx: Float = 0f,
            var node: Int = -1,
            var leaf: Int = -1,
            var labeled: Boolean = false,
            var x: Float = 0f,
            var y: Float = 0f,
            var pos: Int = 0,
            var bary: Float = 0f,
            val up: MutableList<Int> = mutableListOf(),
            val down: MutableList<Int> = mutableListOf(),
            val path: MutableList<PathEntry> = mutableListOf(),
        )

        private data class Box(
            var l: Float = 0f,
            var r: Float = 0f,
            var t: Float = 0f,
            var b: Float = 0f,
            var valid: Boolean = false,
        )

        private data class DagEdge(
            val u: Int,
            val v: Int,
            val edge: Int,
            var reversed: Boolean = false,
            val chain: MutableList<Int> = mutableListOf(),
            var labelVertex: Int = -1,
        )

        private val dag = mutableListOf<DagEdge>()
        private var rank = IntArray(g.nodes.size)
        private val vertices = mutableListOf<Vertex>()
        private var layers = mutableListOf<MutableList<Int>>()
        private var chains = emptyList<List<Int>>()
        private var firstLayer = IntArray(0)
        private var lastLayer = IntArray(0)
        private var startOff = FloatArray(0)
        private var endOff = FloatArray(0)
        private var endExtra = FloatArray(0)
        private var layerTop = FloatArray(0)
        private var layerBottom = FloatArray(0)
        private var clusterKey = FloatArray(0)
        private var boxes = mutableListOf<Box>()
        private var clusterVertices = emptyList<MutableList<Int>>()
        private var totalY = 0f

        private val headerStart: Boolean get() = g.direction == MermaidDirection.TB
        private val headerEnd: Boolean get() = g.direction == MermaidDirection.BT
        private val headerBreadth: Boolean get() = !vertical

        fun run(): ComputedLayout {
            measure()
            buildDag()
            breakCycles()
            assignRanks()
            buildVertices()
            if (vertices.isNotEmpty()) {
                orderLayers()
                assignY()
                assignX()
                separateClusters()
            }
            finish()
            return ComputedLayout(
                direction = g.direction,
                nodes = nodeBoxes,
                clusters = clusterBoxes,
                edges = edgeRoutes,
                selfLoopSize = selfLoopSize,
            )
        }

        private fun nodeSize(n: MermaidNode, t: MermaidTextMetrics): Pair<Float, Float> {
            val px = o.nodePaddingX
            val py = o.nodePaddingY
            val s = o.scale
            val minW = 2f * o.fontSize
            var w: Float
            var h: Float
            when (n.shape) {
                MermaidNodeShape.DIAMOND -> {
                    w = t.width / 0.6f + px
                    h = t.height / 0.4f + py
                }
                MermaidNodeShape.CIRCLE -> {
                    val dia = max(sqrt(t.width * t.width + t.height * t.height) + 2f * py, minW)
                    return dia to dia
                }
                MermaidNodeShape.STADIUM -> {
                    h = t.height + 2f * py
                    w = t.width + 2f * px + h * 0.5f
                }
                MermaidNodeShape.SUBROUTINE -> {
                    h = t.height + 2f * py
                    w = t.width + 2f * px + 16f * s
                }
                MermaidNodeShape.HEXAGON -> {
                    h = t.height + 2f * py
                    w = t.width + 2f * px + h * 0.5f
                }
                MermaidNodeShape.CYLINDER -> {
                    w = max(t.width + 2f * px, minW)
                    val ry = min(max(w * 0.1f, 4f * s), 10f * s)
                    h = t.height + 2f * py + 2f * ry
                    return w to h
                }
                else -> {
                    w = t.width + 2f * px
                    h = t.height + 2f * py
                }
            }
            return max(w, minW) to max(h, o.fontSize + 2f * py)
        }

        private fun measure() {
            for (i in g.nodes.indices) {
                val t = measureText(o, g.nodes[i].label, o.fontSize, o.maxLabelWidth)
                val (w, h) = nodeSize(g.nodes[i], t)
                nodeBoxes[i].apply {
                    textW = t.width
                    textH = t.height
                    this.w = w
                    this.h = h
                }
            }
            for (c in g.clusters.indices) {
                if (!g.clusters[c].present || g.clusters[c].title.isEmpty()) continue
                val t = measureText(o, g.clusters[c].title, o.titleFontSize, 0f)
                clusterBoxes[c].titleW = t.width
                clusterBoxes[c].titleH = t.height
            }
            for (e in g.edges.indices) {
                val edge = g.edges[e]
                if (edge.label.isEmpty() || edge.invisible) continue
                val t = measureText(o, edge.label, o.edgeLabelFontSize, o.maxLabelWidth)
                edgeRoutes[e].apply {
                    hasLabel = true
                    labelW = t.width + 2f * o.edgeLabelPadX
                    labelH = t.height + 2f * o.edgeLabelPadY
                }
            }
        }

        private fun buildDag() {
            val cCount = g.clusters.size
            val first = IntArray(cCount) { -1 }
            val last = IntArray(cCount) { -1 }
            for (i in g.nodes.indices) {
                var c = g.nodes[i].cluster
                while (c >= 0) {
                    if (first[c] < 0) first[c] = i
                    last[c] = i
                    c = g.clusters[c].parent
                }
            }
            for (e in g.edges.indices) {
                val edge = g.edges[e]
                val u = if (edge.from >= 0) edge.from else last[-edge.from - 1]
                val v = if (edge.to >= 0) edge.to else first[-edge.to - 1]
                val route = edgeRoutes[e]
                route.from = edge.from
                route.to = edge.to
                if (u < 0 || v < 0) continue
                if (u == v) {
                    if (edge.from == edge.to && !edge.invisible) {
                        route.drawn = true
                        route.selfLoop = true
                    }
                    continue
                }
                dag += DagEdge(u = u, v = v, edge = e)
            }
        }

        private fun breakCycles() {
            val nCount = g.nodes.size
            val outs = Array(nCount) { mutableListOf<Int>() }
            for (k in dag.indices) outs[dag[k].u] += k
            val state = IntArray(nCount)
            val stack = ArrayDeque<IntArray>() // [node, nextOutIdx]
            for (root in 0 until nCount) {
                if (state[root] != 0) continue
                state[root] = 1
                stack.addLast(intArrayOf(root, 0))
                while (stack.isNotEmpty()) {
                    val top = stack.last()
                    val n = top[0]
                    if (top[1] < outs[n].size) {
                        val k = outs[n][top[1]++]
                        val w = dag[k].v
                        if (state[w] == 1) {
                            dag[k].reversed = true
                        } else if (state[w] == 0) {
                            state[w] = 1
                            stack.addLast(intArrayOf(w, 0))
                        }
                    } else {
                        state[n] = 2
                        stack.removeLast()
                    }
                }
            }
        }

        private fun dagFrom(d: DagEdge): Int = if (d.reversed) d.v else d.u
        private fun dagTo(d: DagEdge): Int = if (d.reversed) d.u else d.v

        private fun assignRanks() {
            val nCount = g.nodes.size
            val outs = Array(nCount) { mutableListOf<Int>() }
            val indeg = IntArray(nCount)
            for (d in dag) {
                outs[dagFrom(d)] += dagTo(d)
                indeg[dagTo(d)]++
            }
            val remaining = indeg.copyOf()
            val topo = ArrayList<Int>(nCount)
            for (i in 0 until nCount) {
                if (remaining[i] == 0) topo += i
            }
            rank = IntArray(nCount)
            var h = 0
            while (h < topo.size) {
                val n = topo[h++]
                for (w in outs[n]) {
                    rank[w] = max(rank[w], rank[n] + 1)
                    if (--remaining[w] == 0) topo += w
                }
            }
            for (idx in topo.indices.reversed()) {
                val n = topo[idx]
                if (indeg[n] != 0 || outs[n].isEmpty()) continue
                var best = rank[outs[n][0]]
                for (w in outs[n]) best = min(best, rank[w])
                rank[n] = max(rank[n], best - 1)
            }
            if (nCount > 0) {
                var lowest = rank[0]
                for (i in 1 until nCount) lowest = min(lowest, rank[i])
                for (i in 0 until nCount) rank[i] -= lowest
            }
        }

        private fun lca(a: Int, b: Int): Int {
            if (a < 0 || b < 0) return -1
            val ca = chains[a]
            val cb = chains[b]
            var result = -1
            var i = 0
            while (i < ca.size && i < cb.size && ca[i] == cb[i]) {
                result = ca[i]
                i++
            }
            return result
        }

        private fun endpointCluster(endpoint: Int): Int =
            if (endpoint >= 0) g.nodes[endpoint].cluster else -endpoint - 1

        private fun buildVertices() {
            val nCount = g.nodes.size
            val cCount = g.clusters.size
            chains = List(cCount) { c ->
                val list = mutableListOf<Int>()
                var a = c
                while (a >= 0) {
                    list += a
                    a = g.clusters[a].parent
                }
                list.reverse()
                list
            }
            for (i in 0 until nCount) {
                val nb = nodeBoxes[i]
                vertices += Vertex(
                    node = i,
                    layer = 2 * rank[i],
                    leaf = g.nodes[i].cluster,
                    b = if (vertical) nb.w else nb.h,
                    d = if (vertical) nb.h else nb.w,
                )
            }
            for (e in g.edges.indices) {
                val route = edgeRoutes[e]
                if (!route.selfLoop) continue
                val v = vertices[g.edges[e].from]
                var extra = selfLoopSize * 1.2f
                if (route.hasLabel) extra += (if (vertical) route.labelW else route.labelH) + 4f * o.scale
                v.rx = max(v.rx, extra)
            }
            for (d in dag) {
                val a = dagFrom(d)
                val b = dagTo(d)
                val span = vertices[b].layer - vertices[a].layer
                val edge = g.edges[d.edge]
                val leaf = lca(endpointCluster(edge.from), endpointCluster(edge.to))
                val count = span - 1
                var labelIndex = -1
                if (edgeRoutes[d.edge].hasLabel && count > 0) {
                    labelIndex = (count - 1) / 2
                    if ((vertices[a].layer + 1 + labelIndex) % 2 == 0 && labelIndex > 0) labelIndex--
                }
                d.chain += a
                for (k in 0 until count) {
                    val dummy = Vertex(layer = vertices[a].layer + 1 + k, leaf = leaf)
                    if (k == labelIndex) {
                        val route = edgeRoutes[d.edge]
                        dummy.labeled = true
                        dummy.b = if (vertical) route.labelW else route.labelH
                        dummy.d = if (vertical) route.labelH else route.labelW
                        d.labelVertex = vertices.size
                    }
                    d.chain += vertices.size
                    vertices += dummy
                }
                d.chain += b
                for (k in 0 until d.chain.size - 1) {
                    vertices[d.chain[k]].down += d.chain[k + 1]
                    vertices[d.chain[k + 1]].up += d.chain[k]
                }
            }
            val maxLayer = vertices.maxOfOrNull { it.layer } ?: -1
            layers = MutableList(if (vertices.isEmpty()) 0 else maxLayer + 1) { mutableListOf() }
            clusterVertices = List(cCount) { mutableListOf() }
            for (i in vertices.indices) {
                val leaf = vertices[i].leaf
                if (leaf >= 0) clusterVertices[leaf] += i
            }
        }

        private fun initialOrder() {
            val seen = BooleanArray(vertices.size)
            val stack = ArrayDeque<Int>()
            fun visit(start: Int) {
                stack.addLast(start)
                while (stack.isNotEmpty()) {
                    val v = stack.removeLast()
                    if (seen[v]) continue
                    seen[v] = true
                    layers[vertices[v].layer] += v
                    val down = vertices[v].down
                    for (k in down.indices.reversed()) {
                        if (!seen[down[k]]) stack.addLast(down[k])
                    }
                }
            }
            for (i in g.nodes.indices) {
                if (vertices[i].up.isEmpty()) visit(i)
            }
            for (i in vertices.indices) {
                if (!seen[i]) visit(i)
            }
            for (layer in layers) {
                for (p in layer.indices) vertices[layer[p]].pos = p
            }
        }

        private fun normalized(v: Int): Float {
            val x = vertices[v]
            return (x.pos + 0.5f) / layers[x.layer].size.toFloat()
        }

        private fun computeClusterKeys() {
            val cCount = g.clusters.size
            clusterKey = FloatArray(cCount)
            if (cCount == 0) return
            val count = IntArray(cCount)
            for (v in vertices.indices) {
                val leaf = vertices[v].leaf
                if (leaf < 0) continue
                val p = normalized(v)
                for (c in chains[leaf]) {
                    clusterKey[c] += p
                    count[c]++
                }
            }
            for (c in 0 until cCount) {
                if (count[c] > 0) clusterKey[c] /= count[c].toFloat()
            }
        }

        private fun buildPath(v: Int) {
            val x = vertices[v]
            x.path.clear()
            if (x.leaf >= 0) {
                for (c in chains[x.leaf]) x.path += PathEntry(clusterKey[c], c)
            }
            x.path += PathEntry(x.bary, -(v + 1))
        }

        private fun sortLayer(layerIdx: Int) {
            val l = layers[layerIdx]
            for (v in l) buildPath(v)
            l.sortWith { a, b -> comparePaths(vertices[a].path, vertices[b].path) }
            for (p in l.indices) vertices[l[p]].pos = p
        }

        private fun barycentres(layerIdx: Int, fromUp: Boolean) {
            for (v in layers[layerIdx]) {
                val neighbors = if (fromUp) vertices[v].up else vertices[v].down
                if (neighbors.isEmpty()) {
                    vertices[v].bary = normalized(v)
                } else {
                    var sum = 0f
                    for (w in neighbors) sum += normalized(w)
                    vertices[v].bary = sum / neighbors.size.toFloat()
                }
            }
        }

        private fun orderLayers() {
            initialOrder()
            val lCount = layers.size
            for (sweep in 0 until 4) {
                computeClusterKeys()
                if (sweep % 2 == 0) {
                    for (l in 1 until lCount) {
                        barycentres(l, true)
                        sortLayer(l)
                    }
                } else {
                    for (l in lCount - 2 downTo 0) {
                        barycentres(l, false)
                        sortLayer(l)
                    }
                }
            }
            computeClusterKeys()
            for (l in 0 until lCount) {
                for (v in layers[l]) vertices[v].bary = normalized(v)
                sortLayer(l)
            }
        }

        private fun clusterSpans() {
            val cCount = g.clusters.size
            firstLayer = IntArray(cCount) { -1 }
            lastLayer = IntArray(cCount) { -1 }
            for (i in g.nodes.indices) {
                var c = g.nodes[i].cluster
                while (c >= 0) {
                    val l = vertices[i].layer
                    if (firstLayer[c] < 0 || l < firstLayer[c]) firstLayer[c] = l
                    if (lastLayer[c] < 0 || l > lastLayer[c]) lastLayer[c] = l
                    c = g.clusters[c].parent
                }
            }
        }

        private fun clusterLive(c: Int): Boolean = g.clusters[c].present && firstLayer[c] >= 0

        private fun computeOffsets() {
            val cCount = g.clusters.size
            startOff = FloatArray(cCount)
            endOff = FloatArray(cCount)
            for (c in cCount - 1 downTo 0) {
                if (!clusterLive(c)) continue
                val title = clusterBoxes[c].titleH
                var innerStart = 0f
                var innerEnd = 0f
                for (child in g.clusters[c].children) {
                    if (!clusterLive(child)) continue
                    if (firstLayer[child] == firstLayer[c]) innerStart = max(innerStart, startOff[child])
                    if (lastLayer[child] == lastLayer[c]) innerEnd = max(innerEnd, endOff[child])
                }
                startOff[c] = (if (headerStart) 2f * pad + title else pad) + innerStart
                endOff[c] = (if (headerEnd) 2f * pad + title else pad) + endExtra[c] + innerEnd
            }
        }

        private fun placeLayers() {
            computeOffsets()
            val lCount = layers.size
            val cCount = g.clusters.size
            val depth = FloatArray(lCount)
            val above = FloatArray(lCount)
            val below = FloatArray(lCount)
            for (l in 0 until lCount) {
                for (v in layers[l]) depth[l] = max(depth[l], vertices[v].d)
            }
            for (c in 0 until cCount) {
                if (!clusterLive(c)) continue
                above[firstLayer[c]] = max(above[firstLayer[c]], startOff[c])
                below[lastLayer[c]] = max(below[lastLayer[c]], endOff[c])
            }
            layerTop = FloatArray(lCount)
            layerBottom = FloatArray(lCount)
            var y = above[0]
            for (l in 0 until lCount) {
                if (l > 0) y = layerBottom[l - 1] + below[l - 1] + o.rankGap / 2f + above[l]
                layerTop[l] = y
                layerBottom[l] = y + depth[l]
            }
            totalY = layerBottom[lCount - 1] + below[lCount - 1]
            for (v in vertices) v.y = layerTop[v.layer] + depth[v.layer] / 2f
        }

        private fun clusterTop(c: Int): Float = layerTop[firstLayer[c]] - startOff[c]
        private fun clusterBottom(c: Int): Float = layerBottom[lastLayer[c]] + endOff[c]

        private fun assignY() {
            clusterSpans()
            endExtra = FloatArray(g.clusters.size)
            placeLayers()
            if (!headerBreadth) return
            repeat(3) {
                var changed = false
                for (c in g.clusters.indices) {
                    if (!clusterLive(c)) continue
                    val need = clusterBoxes[c].titleW + 2f * pad
                    val have = clusterBottom(c) - clusterTop(c)
                    if (have + 0.01f < need) {
                        endExtra[c] += need - have
                        changed = true
                    }
                }
                if (!changed) return
                placeLayers()
            }
        }

        private fun gapBetween(a: Vertex, b: Vertex): Float {
            val ra = a.node >= 0
            val rb = b.node >= 0
            if (ra && rb) return o.nodeGap
            if (!ra && !rb && !a.labeled && !b.labeled) return o.nodeGap / 4f
            return o.nodeGap / 2f
        }

        private fun separation(a: Int, b: Int): Float {
            val va = vertices[a]
            val vb = vertices[b]
            return va.b / 2f + va.rx + vb.b / 2f + gapBetween(va, vb)
        }

        private fun placeLayer(layer: List<Int>, desired: FloatArray) {
            val n = layer.size
            if (n == 0) return
            val left = FloatArray(n)
            val right = FloatArray(n)
            left[0] = desired[0]
            for (i in 1 until n) left[i] = max(desired[i], left[i - 1] + separation(layer[i - 1], layer[i]))
            right[n - 1] = desired[n - 1]
            for (i in n - 2 downTo 0) right[i] = min(desired[i], right[i + 1] - separation(layer[i], layer[i + 1]))
            for (i in 0 until n) vertices[layer[i]].x = (left[i] + right[i]) / 2f
        }

        private fun assignX() {
            for (layer in layers) {
                var x = 0f
                for (i in layer.indices) {
                    if (i > 0) x += separation(layer[i - 1], layer[i])
                    vertices[layer[i]].x = x
                }
                val mid = x / 2f
                for (v in layer) vertices[v].x -= mid
            }
            val lCount = layers.size
            for (pass in 0 until 8) {
                val down = pass % 2 == 0
                val both = pass >= 6
                for (k in 0 until lCount) {
                    val l = if (down) k else lCount - 1 - k
                    val layer = layers[l]
                    val desired = FloatArray(layer.size)
                    for (i in layer.indices) {
                        val v = vertices[layer[i]]
                        var sum = 0f
                        var count = 0
                        if (down || both) {
                            for (w in v.up) {
                                sum += vertices[w].x
                                count++
                            }
                        }
                        if (!down || both) {
                            for (w in v.down) {
                                sum += vertices[w].x
                                count++
                            }
                        }
                        desired[i] = if (count > 0) sum / count.toFloat() else v.x
                    }
                    placeLayer(layer, desired)
                }
            }
        }

        private fun vertexBox(i: Int): Box {
            val v = vertices[i]
            return Box(
                l = v.x - v.b / 2f,
                r = v.x + v.b / 2f + v.rx,
                t = v.y - v.d / 2f,
                b = v.y + v.d / 2f,
                valid = true,
            )
        }

        private fun computeBoxes() {
            val cCount = g.clusters.size
            boxes = MutableList(cCount) { Box() }
            for (c in cCount - 1 downTo 0) {
                if (!clusterLive(c)) continue
                val box = Box()
                fun add(b: Box) {
                    if (!box.valid) {
                        box.l = b.l
                        box.r = b.r
                        box.t = b.t
                        box.b = b.b
                        box.valid = true
                        return
                    }
                    box.l = min(box.l, b.l)
                    box.r = max(box.r, b.r)
                    box.t = min(box.t, b.t)
                    box.b = max(box.b, b.b)
                }
                for (v in clusterVertices[c]) add(vertexBox(v))
                for (child in g.clusters[c].children) {
                    if (boxes[child].valid) add(boxes[child])
                }
                if (!box.valid) continue
                box.l -= pad + if (headerBreadth) pad + clusterBoxes[c].titleH else 0f
                box.r += pad
                box.t = min(box.t, clusterTop(c))
                box.b = max(box.b, clusterBottom(c))
                if (vertical) box.r = max(box.r, box.l + clusterBoxes[c].titleW + 2f * pad)
                boxes[c] = box
            }
        }

        private fun clusterPath(c: Int): List<PathEntry> =
            if (c < 0) emptyList() else chains[c].map { PathEntry(clusterKey[it], it) }

        private fun prefixOf(prefix: List<PathEntry>, path: List<PathEntry>): Boolean {
            if (prefix.size > path.size) return false
            for (i in prefix.indices) {
                if (prefix[i].id != path[i].id) return false
            }
            return true
        }

        private data class Element(val path: List<PathEntry>, val box: Box, val isCluster: Boolean)

        private fun separateLevel(parent: Int) {
            val elements = mutableListOf<Element>()
            val children = if (parent >= 0) {
                g.clusters[parent].children
            } else {
                g.clusters.indices.filter { g.clusters[it].parent < 0 }
            }
            for (c in children) {
                if (!clusterLive(c) || !boxes[c].valid) continue
                elements += Element(clusterPath(c), boxes[c], isCluster = true)
            }
            if (elements.isEmpty()) return
            for (v in vertices.indices) {
                if (vertices[v].leaf != parent) continue
                elements += Element(vertices[v].path.toList(), vertexBox(v), isCluster = false)
            }
            val order = elements.indices.sortedWith { a, b -> comparePaths(elements[a].path, elements[b].path) }
            val rankOf = IntArray(elements.size)
            for (i in order.indices) rankOf[order[i]] = i
            val gap = o.nodeGap / 2f
            val off = FloatArray(elements.size)
            var running = 0f
            val clustersSeen = mutableListOf<Int>()
            for (j in order.indices) {
                val ej = elements[order[j]]
                var need = 0f
                fun consider(i: Int) {
                    val ei = elements[order[i]]
                    if (!(ei.box.t < ej.box.b && ej.box.t < ei.box.b)) return
                    need = max(need, ei.box.r + off[i] + gap - (ej.box.l + running))
                }
                if (ej.isCluster) {
                    for (i in 0 until j) consider(i)
                    clustersSeen += j
                } else {
                    for (i in clustersSeen) consider(i)
                }
                if (need > 0f) running += need
                off[j] = running
            }
            if (running <= 0f) return
            val elemOfCluster = IntArray(g.clusters.size) { -1 }
            val elemOfVertex = IntArray(vertices.size) { -1 }
            for (i in elements.indices) {
                if (elements[i].isCluster) {
                    elemOfCluster[elements[i].path.last().id] = rankOf[i]
                } else {
                    elemOfVertex[-elements[i].path.last().id - 1] = rankOf[i]
                }
            }
            val depth = if (parent >= 0) chains[parent].size else 0
            val parentPath = clusterPath(parent)
            for (v in vertices.indices) {
                val x = vertices[v]
                if (elemOfVertex[v] >= 0) {
                    x.x += off[elemOfVertex[v]]
                    continue
                }
                if (prefixOf(parentPath, x.path) && x.path.size > depth + 1) {
                    val child = x.path[depth].id
                    if (elemOfCluster[child] >= 0) x.x += off[elemOfCluster[child]]
                    continue
                }
                if (parent >= 0 && comparePaths(parentPath, x.path) < 0 && !prefixOf(parentPath, x.path)) {
                    x.x += running
                }
            }
        }

        private fun separateClusters() {
            val cCount = g.clusters.size
            if (cCount == 0) return
            for (layer in layers) {
                for (v in layer) buildPath(v)
            }
            val parents = (0 until cCount)
                .filter { clusterLive(it) && g.clusters[it].children.isNotEmpty() }
                .sortedByDescending { chains[it].size }
            computeBoxes()
            for (p in parents) {
                separateLevel(p)
                computeBoxes()
            }
            separateLevel(-1)
            computeBoxes()
        }

        private fun mapPoint(x: Float, y: Float): MermaidPoint = when (g.direction) {
            MermaidDirection.BT -> MermaidPoint(x, totalY - y)
            MermaidDirection.LR -> MermaidPoint(y, x)
            MermaidDirection.RL -> MermaidPoint(totalY - y, x)
            MermaidDirection.TB -> MermaidPoint(x, y)
        }

        private fun finish() {
            for (i in 0 until min(g.nodes.size, vertices.size)) {
                val p = mapPoint(vertices[i].x, vertices[i].y)
                nodeBoxes[i].cx = p.x
                nodeBoxes[i].cy = p.y
            }
            if (boxes.size != g.clusters.size) {
                if (vertices.isNotEmpty() && firstLayer.size == g.clusters.size) {
                    computeBoxes()
                } else {
                    boxes = MutableList(g.clusters.size) { Box() }
                }
            }
            for (c in g.clusters.indices) {
                val cb = clusterBoxes[c]
                if (c >= boxes.size || !boxes[c].valid) {
                    cb.w = 0f
                    cb.h = 0f
                    continue
                }
                val b = boxes[c]
                val a = mapPoint(b.l, b.t)
                val z = mapPoint(b.r, b.b)
                cb.x = min(a.x, z.x)
                cb.y = min(a.y, z.y)
                cb.w = abs(z.x - a.x)
                cb.h = abs(z.y - a.y)
            }
            for (d in dag) {
                val route = edgeRoutes[d.edge]
                if (g.edges[d.edge].invisible) continue
                route.drawn = true
                route.waypoints.clear()
                for (v in d.chain) route.waypoints += mapPoint(vertices[v].x, vertices[v].y)
                if (d.reversed) route.waypoints.reverse()
                if (d.labelVertex >= 0) {
                    val p = mapPoint(vertices[d.labelVertex].x, vertices[d.labelVertex].y)
                    route.labelCx = p.x
                    route.labelCy = p.y
                } else if (route.hasLabel && route.waypoints.size >= 2) {
                    val a = route.waypoints.first()
                    val b = route.waypoints.last()
                    route.labelCx = (a.x + b.x) / 2f
                    route.labelCy = (a.y + b.y) / 2f
                }
            }
        }
    }

    private class Emitter(
        private val g: MermaidGraph,
        private val l: ComputedLayout,
        private val o: ResolvedOptions,
    ) {
        private val s = o.scale
        private val pad = 10f * o.scale
        private val vertical = l.direction == MermaidDirection.TB || l.direction == MermaidDirection.BT
        private val axis: MermaidPoint = when (l.direction) {
            MermaidDirection.BT -> MermaidPoint(0f, -1f)
            MermaidDirection.LR -> MermaidPoint(1f, 0f)
            MermaidDirection.RL -> MermaidPoint(-1f, 0f)
            MermaidDirection.TB -> MermaidPoint(0f, 1f)
        }
        private val rawCommands = mutableListOf<MermaidCommand>()

        fun run(): MermaidDrawList {
            for (c in g.clusters.indices) emitCluster(c)
            for (e in g.edges.indices) emitEdge(e)
            for (n in g.nodes.indices) emitNode(n)
            for (e in g.edges.indices) emitEdgeLabel(e)
            return finish()
        }

        private fun add(a: MermaidPoint, b: MermaidPoint) = MermaidPoint(a.x + b.x, a.y + b.y)
        private fun sub(a: MermaidPoint, b: MermaidPoint) = MermaidPoint(a.x - b.x, a.y - b.y)
        private fun mul(a: MermaidPoint, k: Float) = MermaidPoint(a.x * k, a.y * k)
        private fun dot(a: MermaidPoint, b: MermaidPoint) = a.x * b.x + a.y * b.y
        private fun length(a: MermaidPoint) = sqrt(a.x * a.x + a.y * a.y)
        private fun unit(a: MermaidPoint, fallback: MermaidPoint): MermaidPoint {
            val len = length(a)
            return if (len > 1e-4f) MermaidPoint(a.x / len, a.y / len) else fallback
        }

        private fun lineWidth(style: MermaidStrokeStyle): Float =
            if (style == MermaidStrokeStyle.THICK) 2.5f * s else 1.25f * s

        private fun arrowInset(style: MermaidStrokeStyle): Float =
            (if (style == MermaidStrokeStyle.THICK) 9f else 7f) * s

        private fun emitCluster(c: Int) {
            val b = l.clusters[c]
            if (!g.clusters[c].present || b.w <= 0f || b.h <= 0f) return
            val r = min(8f * s, min(b.w, b.h) / 2f)
            rawCommands += MermaidCommand.FillRoundedRect(MermaidColorRole.SUBGRAPH_FILL, b.x, b.y, b.w, b.h, r)
            rawCommands += MermaidCommand.StrokeRoundedRect(
                MermaidColorRole.SUBGRAPH_STROKE, b.x, b.y, b.w, b.h, r, 1f * s, MermaidStrokeStyle.SOLID,
            )
            val title = g.clusters[c].title
            if (title.isNotEmpty()) {
                rawCommands += MermaidCommand.Text(
                    role = MermaidColorRole.SUBGRAPH_TITLE,
                    text = title,
                    x = b.x + pad,
                    y = b.y + pad,
                    width = b.titleW,
                    height = b.titleH,
                    fontSize = o.titleFontSize,
                    align = MermaidTextAlign.LEFT,
                )
            }
        }

        private fun clipNode(n: Int, toward: MermaidPoint): MermaidPoint {
            val nb = l.nodes[n]
            val c = MermaidPoint(nb.cx, nb.cy)
            val d = sub(toward, c)
            val a = nb.w / 2f
            val b = nb.h / 2f
            if (abs(d.x) <= 1e-4f && abs(d.y) <= 1e-4f) return c
            val t = when (g.nodes[n].shape) {
                MermaidNodeShape.DIAMOND -> 1f / (abs(d.x) / a + abs(d.y) / b)
                MermaidNodeShape.CIRCLE -> 1f / sqrt((d.x / a) * (d.x / a) + (d.y / b) * (d.y / b))
                else -> {
                    val tx = if (abs(d.x) > 1e-4f) a / abs(d.x) else 1e9f
                    val ty = if (abs(d.y) > 1e-4f) b / abs(d.y) else 1e9f
                    min(tx, ty)
                }
            }
            val safeT = if (t.isFinite()) min(t, 1f) else 0f
            return add(c, mul(d, safeT))
        }

        private fun clipBox(box: ClusterBox, from: MermaidPoint, toward: MermaidPoint): MermaidPoint {
            val d = sub(toward, from)
            var t = 1f
            if (d.x > 1e-4f) t = min(t, (box.x + box.w - from.x) / d.x)
            if (d.x < -1e-4f) t = min(t, (box.x - from.x) / d.x)
            if (d.y > 1e-4f) t = min(t, (box.y + box.h - from.y) / d.y)
            if (d.y < -1e-4f) t = min(t, (box.y - from.y) / d.y)
            val safeT = if (t.isFinite() && t >= 0f) t else 0f
            return add(from, mul(d, safeT))
        }

        private fun clip(endpoint: Int, from: MermaidPoint, toward: MermaidPoint): MermaidPoint {
            if (endpoint < 0) return clipBox(l.clusters[-endpoint - 1], from, toward)
            val nb = l.nodes[endpoint]
            val c = MermaidPoint(nb.cx, nb.cy)
            val d = sub(toward, c)
            val along = dot(d, axis)
            if (abs(along) < 1f) return clipNode(endpoint, toward)
            var lateral = sub(d, mul(axis, along))
            val limit = (if (vertical) nb.w else nb.h) / 4f
            val n = length(lateral)
            if (n > limit && n > 0f) lateral = mul(lateral, limit / n)
            val reach = nb.w + nb.h
            return clipNode(endpoint, add(c, add(mul(axis, if (along > 0f) reach else -reach), lateral)))
        }

        private fun emitArrow(tip: MermaidPoint, dir: MermaidPoint, style: MermaidStrokeStyle) {
            val len = (if (style == MermaidStrokeStyle.THICK) 10f else 8f) * s
            val half = (if (style == MermaidStrokeStyle.THICK) 5.5f else 4.5f) * s
            val base = sub(tip, mul(dir, len))
            val perp = MermaidPoint(-dir.y, dir.x)
            rawCommands += MermaidCommand.FillPolygon(
                role = MermaidColorRole.EDGE_ARROW,
                points = listOf(tip, add(base, mul(perp, half)), sub(base, mul(perp, half))),
            )
        }

        private fun segmentTangent(a: MermaidPoint, b: MermaidPoint): MermaidPoint {
            val t = dot(sub(b, a), axis)
            if (abs(t) > 1f) return if (t > 0f) axis else mul(axis, -1f)
            return unit(sub(b, a), axis)
        }

        private fun emitEdge(e: Int) {
            val r = l.edges[e]
            val edge = g.edges[e]
            if (!r.drawn || edge.invisible) return
            if (r.selfLoop) {
                emitSelfLoop(e)
                return
            }
            if (r.waypoints.size < 2) return
            val q = r.waypoints.toMutableList()
            val m = q.size - 1
            val start = clip(edge.from, q[0], q[1])
            val end = clip(edge.to, q[m], q[m - 1])
            q[0] = start
            q[m] = end
            val style = edge.style
            val endDir = segmentTangent(q[m - 1], q[m])
            val startDir = mul(segmentTangent(q[0], q[1]), -1f)
            if (edge.arrowEnd) q[m] = sub(end, mul(endDir, arrowInset(style)))
            if (edge.arrowStart) q[0] = sub(start, mul(startDir, arrowInset(style)))
            val pts = ArrayList<MermaidPoint>(1 + 3 * m)
            pts += q[0]
            for (i in 0 until m) {
                val a = q[i]
                val b = q[i + 1]
                val t = dot(sub(b, a), axis)
                val c1: MermaidPoint
                val c2: MermaidPoint
                if (abs(t) > 1f) {
                    c1 = add(a, mul(axis, t / 2f))
                    c2 = sub(b, mul(axis, t / 2f))
                } else {
                    c1 = add(a, mul(sub(b, a), 1f / 3f))
                    c2 = add(a, mul(sub(b, a), 2f / 3f))
                }
                pts += c1
                pts += c2
                pts += b
            }
            rawCommands += MermaidCommand.StrokeCubic(
                role = MermaidColorRole.EDGE_STROKE,
                points = pts,
                lineWidth = lineWidth(style),
                style = style,
            )
            if (edge.arrowEnd) emitArrow(end, endDir, style)
            if (edge.arrowStart) emitArrow(start, startDir, style)
        }

        private fun breadthDir(): MermaidPoint = if (vertical) MermaidPoint(1f, 0f) else MermaidPoint(0f, 1f)
        private fun rankDir(): MermaidPoint = if (vertical) MermaidPoint(0f, 1f) else MermaidPoint(1f, 0f)

        private fun emitSelfLoop(e: Int) {
            val edge = g.edges[e]
            val nb = l.nodes[edge.from]
            val c = MermaidPoint(nb.cx, nb.cy)
            val bDir = breadthDir()
            val rDir = rankDir()
            val hb = (if (vertical) nb.w else nb.h) / 2f
            val hd = (if (vertical) nb.h else nb.w) / 2f
            val loopSize = l.selfLoopSize
            val start = clipNode(edge.from, add(c, sub(mul(bDir, hb * 2f), mul(rDir, hd * 0.8f))))
            val end = clipNode(edge.from, add(c, add(mul(bDir, hb * 2f), mul(rDir, hd * 0.8f))))
            val c1 = add(start, sub(mul(bDir, loopSize * 1.4f), mul(rDir, loopSize * 0.3f)))
            val c2 = add(end, add(mul(bDir, loopSize * 1.4f), mul(rDir, loopSize * 0.3f)))
            val style = edge.style
            val dir = unit(sub(end, c2), mul(bDir, -1f))
            val tail = if (edge.arrowEnd) sub(end, mul(dir, arrowInset(style))) else end
            rawCommands += MermaidCommand.StrokeCubic(
                role = MermaidColorRole.EDGE_STROKE,
                points = listOf(start, c1, c2, tail),
                lineWidth = lineWidth(style),
                style = style,
            )
            if (edge.arrowEnd) emitArrow(end, dir, style)
        }

        private fun emitEdgeLabel(e: Int) {
            val r = l.edges[e]
            if (!r.drawn || !r.hasLabel) return
            var cx = r.labelCx
            var cy = r.labelCy
            if (r.selfLoop) {
                val nb = l.nodes[g.edges[e].from]
                val bDir = breadthDir()
                val hb = (if (vertical) nb.w else nb.h) / 2f
                val lb = if (vertical) r.labelW else r.labelH
                val p = add(MermaidPoint(nb.cx, nb.cy), mul(bDir, hb + l.selfLoopSize * 1.2f + lb / 2f + 2f * s))
                cx = p.x
                cy = p.y
            }
            val w = r.labelW
            val h = r.labelH
            rawCommands += MermaidCommand.FillRoundedRect(
                role = MermaidColorRole.EDGE_LABEL_BG,
                x = cx - w / 2f,
                y = cy - h / 2f,
                width = w,
                height = h,
                radius = min(h / 2f, 6f * s),
            )
            val tw = max(0f, w - 2f * o.edgeLabelPadX)
            val th = max(0f, h - 2f * o.edgeLabelPadY)
            rawCommands += MermaidCommand.Text(
                role = MermaidColorRole.EDGE_LABEL_TEXT,
                text = g.edges[e].label,
                x = cx - tw / 2f,
                y = cy - th / 2f,
                width = tw,
                height = th,
                fontSize = o.edgeLabelFontSize,
                align = MermaidTextAlign.CENTER,
            )
        }

        private fun emitNode(n: Int) {
            val node = g.nodes[n]
            val nb = l.nodes[n]
            val fill = if (node.accent) MermaidColorRole.ACCENT_FILL else MermaidColorRole.NODE_FILL
            val stroke = if (node.accent) MermaidColorRole.ACCENT_STROKE else MermaidColorRole.NODE_STROKE
            val ink = if (node.accent) MermaidColorRole.ACCENT_TEXT else MermaidColorRole.NODE_TEXT
            val lw = (if (node.accent) 1.25f else 1f) * s
            val x0 = nb.cx - nb.w / 2f
            val y0 = nb.cy - nb.h / 2f
            val w = nb.w
            val h = nb.h
            var textShift = 0f

            when (node.shape) {
                MermaidNodeShape.RECT, MermaidNodeShape.ROUNDED, MermaidNodeShape.STADIUM -> {
                    val rawRadius = when (node.shape) {
                        MermaidNodeShape.RECT -> 4f * s
                        MermaidNodeShape.ROUNDED -> min(10f * s, max(0f, h / 2f - 1f))
                        else -> h / 2f
                    }
                    val radius = min(rawRadius, min(w, h) / 2f)
                    rawCommands += MermaidCommand.FillRoundedRect(fill, x0, y0, w, h, radius)
                    rawCommands += MermaidCommand.StrokeRoundedRect(stroke, x0, y0, w, h, radius, lw)
                }
                MermaidNodeShape.SUBROUTINE -> {
                    val inset = 8f * s
                    val r = min(2f * s, min(w, h) / 2f)
                    rawCommands += MermaidCommand.FillRoundedRect(fill, x0, y0, w, h, r)
                    rawCommands += MermaidCommand.StrokeRoundedRect(stroke, x0, y0, w, h, r, lw)
                    rawCommands += MermaidCommand.StrokePolyline(
                        stroke, listOf(MermaidPoint(x0 + inset, y0), MermaidPoint(x0 + inset, y0 + h)), lw,
                    )
                    rawCommands += MermaidCommand.StrokePolyline(
                        stroke, listOf(MermaidPoint(x0 + w - inset, y0), MermaidPoint(x0 + w - inset, y0 + h)), lw,
                    )
                }
                MermaidNodeShape.DIAMOND -> {
                    val p = listOf(
                        MermaidPoint(nb.cx, y0),
                        MermaidPoint(x0 + w, nb.cy),
                        MermaidPoint(nb.cx, y0 + h),
                        MermaidPoint(x0, nb.cy),
                    )
                    rawCommands += MermaidCommand.FillPolygon(fill, p)
                    rawCommands += MermaidCommand.StrokePolygon(stroke, p, lw)
                }
                MermaidNodeShape.HEXAGON -> {
                    val inset = h / 4f
                    val p = listOf(
                        MermaidPoint(x0 + inset, y0),
                        MermaidPoint(x0 + w - inset, y0),
                        MermaidPoint(x0 + w, nb.cy),
                        MermaidPoint(x0 + w - inset, y0 + h),
                        MermaidPoint(x0 + inset, y0 + h),
                        MermaidPoint(x0, nb.cy),
                    )
                    rawCommands += MermaidCommand.FillPolygon(fill, p)
                    rawCommands += MermaidCommand.StrokePolygon(stroke, p, lw)
                }
                MermaidNodeShape.CIRCLE -> {
                    rawCommands += MermaidCommand.FillEllipse(fill, x0, y0, w, h)
                    rawCommands += MermaidCommand.StrokeEllipse(stroke, x0, y0, w, h, lw)
                }
                MermaidNodeShape.CYLINDER -> {
                    val ry = min(max(w * 0.1f, 4f * s), 10f * s)
                    val rx = w / 2f
                    val steps = 12
                    val pts = ArrayList<MermaidPoint>(2 * (steps + 1))
                    for (k in 0..steps) {
                        val angle = PI - PI * k / steps
                        pts += MermaidPoint(
                            nb.cx + rx * cos(angle).toFloat(),
                            y0 + ry - ry * sin(angle).toFloat(),
                        )
                    }
                    for (k in 0..steps) {
                        val angle = PI * k / steps
                        pts += MermaidPoint(
                            nb.cx + rx * cos(angle).toFloat(),
                            y0 + h - ry + ry * sin(angle).toFloat(),
                        )
                    }
                    rawCommands += MermaidCommand.FillPolygon(fill, pts)
                    rawCommands += MermaidCommand.StrokePolygon(stroke, pts, lw)
                    rawCommands += MermaidCommand.StrokeEllipse(stroke, x0, y0, w, 2f * ry, lw)
                    textShift = ry / 2f
                }
            }
            if (node.label.isNotEmpty()) {
                rawCommands += MermaidCommand.Text(
                    role = ink,
                    text = node.label,
                    x = nb.cx - nb.textW / 2f,
                    y = nb.cy - nb.textH / 2f + textShift,
                    width = nb.textW,
                    height = nb.textH,
                    fontSize = o.fontSize,
                    align = MermaidTextAlign.CENTER,
                )
            }
        }

        private fun finish(): MermaidDrawList {
            var minX = 0f
            var minY = 0f
            var maxX = 0f
            var maxY = 0f
            var any = false
            fun include(x: Float, y: Float) {
                val fx = finiteOr(x, 0f)
                val fy = finiteOr(y, 0f)
                if (!any) {
                    minX = fx
                    maxX = fx
                    minY = fy
                    maxY = fy
                    any = true
                } else {
                    minX = min(minX, fx)
                    maxX = max(maxX, fx)
                    minY = min(minY, fy)
                    maxY = max(maxY, fy)
                }
            }
            for (cmd in rawCommands) {
                when (cmd) {
                    is MermaidCommand.FillRoundedRect -> {
                        include(cmd.x, cmd.y)
                        include(cmd.x + cmd.width, cmd.y + cmd.height)
                    }
                    is MermaidCommand.StrokeRoundedRect -> {
                        val grow = cmd.lineWidth / 2f
                        include(cmd.x - grow, cmd.y - grow)
                        include(cmd.x + cmd.width + grow, cmd.y + cmd.height + grow)
                    }
                    is MermaidCommand.FillEllipse -> {
                        include(cmd.x, cmd.y)
                        include(cmd.x + cmd.width, cmd.y + cmd.height)
                    }
                    is MermaidCommand.StrokeEllipse -> {
                        val grow = cmd.lineWidth / 2f
                        include(cmd.x - grow, cmd.y - grow)
                        include(cmd.x + cmd.width + grow, cmd.y + cmd.height + grow)
                    }
                    is MermaidCommand.FillPolygon -> cmd.points.forEach { include(it.x, it.y) }
                    is MermaidCommand.StrokePolygon -> cmd.points.forEach { include(it.x, it.y) }
                    is MermaidCommand.StrokePolyline -> cmd.points.forEach { include(it.x, it.y) }
                    is MermaidCommand.StrokeCubic -> cmd.points.forEach { include(it.x, it.y) }
                    is MermaidCommand.Text -> {
                        include(cmd.x, cmd.y)
                        include(cmd.x + cmd.width, cmd.y + cmd.height)
                    }
                }
            }
            val dx = o.padding - minX
            val dy = o.padding - minY
            val totalW = finiteOr(maxX - minX + 2f * o.padding, 2f * o.padding)
            val totalH = finiteOr(maxY - minY + 2f * o.padding, 2f * o.padding)
            fun shift(p: MermaidPoint) = MermaidPoint(finiteOr(p.x + dx, 0f), finiteOr(p.y + dy, 0f))

            val shifted = ArrayList<MermaidCommand>(rawCommands.size + 1)
            shifted += MermaidCommand.FillRoundedRect(
                role = MermaidColorRole.SURFACE,
                x = 0f,
                y = 0f,
                width = totalW,
                height = totalH,
                radius = 0f,
            )
            for (cmd in rawCommands) {
                shifted += when (cmd) {
                    is MermaidCommand.FillRoundedRect -> cmd.copy(
                        x = finiteOr(cmd.x + dx, 0f),
                        y = finiteOr(cmd.y + dy, 0f),
                        width = max(0f, finiteOr(cmd.width, 0f)),
                        height = max(0f, finiteOr(cmd.height, 0f)),
                    )
                    is MermaidCommand.StrokeRoundedRect -> cmd.copy(
                        x = finiteOr(cmd.x + dx, 0f),
                        y = finiteOr(cmd.y + dy, 0f),
                        width = max(0f, finiteOr(cmd.width, 0f)),
                        height = max(0f, finiteOr(cmd.height, 0f)),
                    )
                    is MermaidCommand.FillEllipse -> cmd.copy(
                        x = finiteOr(cmd.x + dx, 0f),
                        y = finiteOr(cmd.y + dy, 0f),
                        width = max(0f, finiteOr(cmd.width, 0f)),
                        height = max(0f, finiteOr(cmd.height, 0f)),
                    )
                    is MermaidCommand.StrokeEllipse -> cmd.copy(
                        x = finiteOr(cmd.x + dx, 0f),
                        y = finiteOr(cmd.y + dy, 0f),
                        width = max(0f, finiteOr(cmd.width, 0f)),
                        height = max(0f, finiteOr(cmd.height, 0f)),
                    )
                    is MermaidCommand.FillPolygon -> cmd.copy(points = cmd.points.map(::shift))
                    is MermaidCommand.StrokePolygon -> cmd.copy(points = cmd.points.map(::shift))
                    is MermaidCommand.StrokePolyline -> cmd.copy(points = cmd.points.map(::shift))
                    is MermaidCommand.StrokeCubic -> cmd.copy(points = cmd.points.map(::shift))
                    is MermaidCommand.Text -> cmd.copy(
                        x = finiteOr(cmd.x + dx, 0f),
                        y = finiteOr(cmd.y + dy, 0f),
                        width = max(0f, finiteOr(cmd.width, 0f)),
                        height = max(0f, finiteOr(cmd.height, 0f)),
                    )
                }
            }
            return MermaidDrawList(
                width = totalW,
                height = totalH,
                commands = shifted,
                nodeCount = g.nodes.size,
                edgeCount = g.edges.size,
            )
        }
    }
}
