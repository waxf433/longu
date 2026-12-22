package com.longu.ll

import org.xml.sax.Attributes
import org.xml.sax.InputSource
import org.xml.sax.SAXException
import org.xml.sax.helpers.DefaultHandler
import java.io.StringReader
import java.io.InterruptedIOException
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import javax.xml.parsers.SAXParserFactory

/** Imports only declarative visual timelines. Never evaluates Shimeji expressions or loads code. */
internal object PetPackShimeji {
    data class Frame(val path: String, val durationMs: Int, val anchor: PetFrameLayout.Anchor? = null, val rightPath: String? = null)
    data class Result(val animations: Map<String, List<Frame>>, val warnings: List<String>)
    private data class Node(val tag: String, val attrs: Map<String, String>, val children: MutableList<Node> = mutableListOf())
    private val aliases = linkedMapOf(
        "idle" to listOf("idle", "Stand", "Standing", "Sit", "Sitting", "Stay"),
        "walk" to listOf("walk", "Walk", "Walking"),
        "jump" to listOf("jump", "Jump", "Jumping"),
        "fall" to listOf("fall", "Fall", "Falling"),
        "climb" to listOf("climb", "ClimbWall", "Climbing", "ClimbCeiling"),
        "drag" to listOf("drag", "Dragged", "Dragging", "Resist"),
        "play" to listOf("play", "Play", "Dance", "Dancing", "Spin"))

    fun parse(contents: PetPackArchive.Contents): Result {
        require(contents.format == "shimeji")
        val warnings = linkedSetOf("Shimeji 静态动画子集：仅导入姿势与静态动作顺序；运动仍由龙骨控制，不执行表达式、脚本、Java 或 JAR")
        val root = xml(contents.manifest)
        require(root.tag in setOf("Shimeji", "ActionList")) { "Expected Shimeji/ActionList XML" }
        val lists = if (root.tag == "ActionList") listOf(root) else root.children.filter { it.tag == "ActionList" }
        require(lists.size == 1) { "Expected one ActionList" }
        val definitions = linkedMapOf<String, Node>()
        for (node in lists.single().children) {
            if (node.tag != "Action") { warnings.add("未兼容的 XML 元素已跳过：${node.tag}"); continue }
            val name = node.attrs["Name"] ?: throw IllegalArgumentException("Action Name is required")
            require(name.isNotBlank() && name.length <= 120 && definitions.put(name, node) == null) { "Invalid or duplicate Action Name" }
        }
        require(definitions.size in 1..256) { "Expected 1..256 actions" }
        fun inspect(node: Node) {
            if (node.attrs.containsKey("Condition")) warnings.add("含 Condition 的动画/动作/姿势已跳过，不求值条件")
            if (node.attrs.values.any { it.contains("#{") || it.contains("\u0024{") }) warnings.add("XML 表达式不会执行；必需静态字段含表达式时跳过该分支")
            if (node.attrs.keys.any { it in setOf("Velocity", "X", "Y", "LookRight", "BorderType", "Class", "Loop") })
                warnings.add("速度、动态朝向、边界、类和循环控制未导入；运动与朝向由龙骨控制")
            if (node.tag !in setOf("Shimeji", "ActionList", "Action", "Animation", "Pose", "ActionReference")) warnings.add("未兼容的 XML 元素已跳过：${node.tag}")
            node.children.forEach { inspect(it) }
        }
        inspect(root)
        contents.behaviors?.let {
            xml(it) // Even ignored configuration must not contain unsafe XML.
            warnings.add("behaviors.xml 已安全检查但不执行；条件、概率和行为切换由龙骨替代")
        }
        val cache = mutableMapOf<String, List<Frame>>()
        val visiting = mutableSetOf<String>()
        fun static(node: Node) = !node.attrs.containsKey("Condition")
        fun expand(name: String, depth: Int): List<Frame> {
            cache[name]?.let { return it }
            require(depth <= 32 && visiting.add(name)) { "Cyclic or excessive ActionReference depth: $name" }
            val node = definitions[name] ?: throw IllegalArgumentException("Missing ActionReference: $name")
            val result = mutableListOf<Frame>()
            fun append(frames: List<Frame>) {
                require(result.size + frames.size <= PetPackRules.MAX_SHIMEJI_FRAMES) { "Shimeji action exceeds 256 expanded poses" }
                result.addAll(frames)
            }
            val type = node.attrs["Type"]
            if (type == "Embedded") warnings.add("Embedded 仅读取静态 Animation 姿势，不加载 Class 或执行内置行为")
            if (type != null && type !in setOf("Stay", "Move", "Animate", "Sequence", "Embedded")) {
                warnings.add("未兼容的 Action Type 已跳过：$type")
            } else if (static(node)) {
                val animations = node.children.filter { it.tag == "Animation" && static(it) }
                if (animations.size > 1) warnings.add("同一 Action 有多个静态 Animation，仅使用第一个")
                val chosen = animations.firstOrNull()
                for (child in node.children) {
                    if (!static(child)) continue
                    when (child.tag) {
                        "Animation" -> if (child === chosen) {
                            for (pose in child.children.filter { it.tag == "Pose" && static(it) }) {
                                val imageRight = pose.attrs["ImageRight"]
                                if (imageRight != null && (imageRight.contains("#{") || imageRight.contains("\u0024{"))) {
                                    warnings.add("动态 ImageRight 的姿势已跳过，不求值表达式")
                                    continue
                                }
                                val ticks = pose.attrs["Duration"]?.toIntOrNull()
                                val image = pose.attrs["Image"]
                                if (ticks == null || image == null || image.contains("#{") || image.contains("\u0024{")) {
                                    warnings.add("非静态或缺少 Image/Duration 的 Pose 已跳过")
                                    continue
                                }
                                val rawAnchor = pose.attrs["ImageAnchor"]
                                if (rawAnchor != null && (rawAnchor.contains("#{") || rawAnchor.contains("\u0024{"))) {
                                    warnings.add("动态 ImageAnchor 的姿势已跳过，不求值表达式")
                                    continue
                                }
                                require(ticks in 1..3600) { "Pose Duration must be 1..3600 ticks" }
                                val path = imagePath(image)
                                require(contents.images.containsKey(path)) { "Missing Shimeji image: $path" }
                                val rightPath = imageRight?.let { value ->
                                    imagePath(value).also { require(contents.images.containsKey(it)) { "Missing Shimeji ImageRight: $it" } }
                                }
                                val anchor = rawAnchor?.let { value ->
                                    val pair = value.split(',').map { it.trim().toIntOrNull() }
                                    require(pair.size == 2 && pair.all { it != null && it in -32768..32768 }) {
                                        "ImageAnchor must be two integers within -32768..32768"
                                    }
                                    PetFrameLayout.Anchor(requireNotNull(pair[0]), requireNotNull(pair[1]))
                                }
                                append(listOf(Frame(path, (ticks * 1000 + 30) / 60, anchor, rightPath)))
                            }
                        }
                        "ActionReference" -> {
                            if (type == "Embedded") {
                                warnings.add("Embedded 动作中的 ActionReference 已跳过，仅保留静态 Animation")
                                continue
                            }
                            val target = child.attrs["Name"] ?: throw IllegalArgumentException("ActionReference Name is required")
                            if (target.contains("#{") || target.contains("\u0024{")) {
                                warnings.add("动态 ActionReference 已跳过")
                            } else {
                                if (child.attrs.keys.any { it != "Name" }) warnings.add("ActionReference 仅展开一次，Duration/循环等控制字段未执行")
                                append(expand(target, depth + 1))
                            }
                        }
                    }
                }
            }
            visiting.remove(name)
            return result.toList().also { cache[name] = it }
        }
        // Validate all static references, not only those selected by the action name mapping.
        definitions.keys.forEach { expand(it, 0) }
        val mapped = linkedMapOf<String, List<Frame>>()
        for ((action, names) in aliases) {
            val frames = names.asSequence().mapNotNull { alias -> definitions.keys.firstOrNull { it.equals(alias, true) } }
                .map { cache.getValue(it) }.firstOrNull { it.isNotEmpty() }
            if (frames != null) mapped[action] = frames
        }
        if ("idle" !in mapped) {
            val fallback = definitions.keys.firstOrNull { cache.getValue(it).isNotEmpty() }
                ?: throw IllegalArgumentException("Shimeji XML contains no supported static poses")
            mapped["idle"] = cache.getValue(fallback)
            warnings.add("未找到 Stand/idle，使用首个可播放静态动作作为 idle：$fallback")
        }
        val missing = aliases.keys - mapped.keys
        if (missing.isNotEmpty()) warnings.add("未提供可用静态动作，回退 idle：${missing.joinToString(", ")}")
        return Result(mapped, warnings.toList())
    }

    /** A leading slash in Image is Shimeji's image-root notation, never a filesystem path. */
    internal fun imagePath(value: String): String {
        require(value.isNotEmpty() && !value.startsWith("//")) { "Invalid Shimeji image path" }
        val relative = if (value.startsWith('/')) value.drop(1) else value
        PetPackRules.validatePath(relative)
        val path = if (relative.startsWith("img/")) relative else "img/$relative"
        require(PetPackRules.imagePath(path) && path.endsWith(".png", true)) { "Shimeji Pose requires PNG" }
        return path
    }

    private fun xml(bytes: ByteArray): Node {
        require(bytes.size <= PetPackRules.MAX_MANIFEST_BYTES) { "XML exceeds 128 KiB" }
        // Decode ourselves and pass a Reader: UTF-16/alternate encodings cannot conceal declarations.
        val text = try {
            Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT).decode(ByteBuffer.wrap(bytes)).toString().removePrefix("\uFEFF")
        } catch (error: java.nio.charset.CharacterCodingException) {
            throw IllegalArgumentException("Shimeji XML must be UTF-8", error)
        }
        require(!text.contains('\u0000') && !Regex("<!\\s*(DOCTYPE|ENTITY)", RegexOption.IGNORE_CASE).containsMatchIn(text)) { "DTD/entities are forbidden" }
        val factory = SAXParserFactory.newInstance().apply { isNamespaceAware = true; isValidating = false }
        val reader = factory.newSAXParser().xmlReader
        // Android Expat and desktop Xerces differ in recognized feature names; the mandatory
        // UTF-8 declaration rejection and rejecting resolver also apply on either implementation.
        listOf("http://xml.org/sax/features/external-general-entities", "http://xml.org/sax/features/external-parameter-entities",
            "http://apache.org/xml/features/nonvalidating/load-external-dtd").forEach {
            try { reader.setFeature(it, false) } catch (_: SAXException) { }
        }
        val stack = mutableListOf<Node>()
        var root: Node? = null
        var count = 0
        val handler = object : DefaultHandler() {
            override fun resolveEntity(publicId: String?, systemId: String?): InputSource = throw SAXException("External entities are forbidden")
            override fun processingInstruction(target: String?, data: String?) { throw SAXException("XML processing instructions are forbidden") }
            override fun startElement(uri: String?, localName: String?, qName: String?, attributes: Attributes) {
                if (Thread.currentThread().isInterrupted) throw InterruptedIOException("Pet pack import cancelled")
                require(++count <= 4096 && stack.size < 32 && attributes.length <= 32) { "XML structure exceeds limits" }
                val attrs = linkedMapOf<String, String>()
                for (i in 0 until attributes.length) {
                    val value = attributes.getValue(i)
                    require(value.length <= 2048) { "XML attribute exceeds limits" }
                    attrs[attributes.getLocalName(i).ifBlank { attributes.getQName(i) }] = value
                }
                val node = Node(localName?.ifBlank { qName.orEmpty() } ?: qName.orEmpty(), attrs)
                if (stack.isEmpty()) { require(root == null); root = node } else stack.last().children.add(node)
                stack.add(node)
            }
            override fun endElement(uri: String?, localName: String?, qName: String?) { stack.removeAt(stack.lastIndex) }
            override fun characters(ch: CharArray, start: Int, length: Int) {
                require((start until start + length).all { ch[it].isWhitespace() }) { "XML text content is unsupported" }
            }
            override fun error(e: org.xml.sax.SAXParseException) { throw e }
            override fun fatalError(e: org.xml.sax.SAXParseException) { throw e }
        }
        reader.contentHandler = handler
        reader.entityResolver = handler
        reader.errorHandler = handler
        try { reader.parse(InputSource(StringReader(text))) }
        catch (error: SAXException) { throw IllegalArgumentException("Unsafe or malformed Shimeji XML", error) }
        return requireNotNull(root) { "Empty Shimeji XML" }
    }
}
