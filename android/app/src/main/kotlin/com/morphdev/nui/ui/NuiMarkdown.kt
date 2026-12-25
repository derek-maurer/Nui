package com.morphdev.nui.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.InlineTextContent
import androidx.compose.foundation.text.appendInlineContent
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.Placeholder
import androidx.compose.ui.text.PlaceholderVerticalAlign
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.morphdev.nui.R
import com.morphdev.nui.core.chat.Citation
import org.intellij.markdown.IElementType
import org.intellij.markdown.MarkdownElementTypes
import org.intellij.markdown.MarkdownTokenTypes
import org.intellij.markdown.ast.ASTNode
import org.intellij.markdown.ast.getTextInNode
import org.intellij.markdown.flavours.gfm.GFMElementTypes
import org.intellij.markdown.flavours.gfm.GFMFlavourDescriptor
import org.intellij.markdown.flavours.gfm.GFMTokenTypes
import org.intellij.markdown.parser.MarkdownParser

private val markdownParser = MarkdownParser(GFMFlavourDescriptor())

private val citationMarker = Regex("""\[(\d+)\]""")

private class CitationBadges(
    private val citations: List<Citation>,
    private val accent: Color,
    private val onOpen: (String) -> Unit,
) {
    val inlineContent = mutableMapOf<String, InlineTextContent>()
    private var nextId = 0

    fun append(builder: AnnotatedString.Builder, number: Int) {
        val id = "citation-${nextId++}"
        val digits = number.toString().length
        val circle = when {
            digits > 2 -> 20.sp
            digits > 1 -> 18.sp
            else -> 16.sp
        }
        val fontSize = when {
            digits > 2 -> 8.sp
            digits > 1 -> 9.sp
            else -> 10.sp
        }
        val citation = citations.getOrNull(number - 1)
        inlineContent[id] = InlineTextContent(
            Placeholder(
                width = circle,
                height = circle,
                placeholderVerticalAlign = PlaceholderVerticalAlign.TextCenter,
            ),
        ) {
            val circleSize = with(androidx.compose.ui.platform.LocalDensity.current) {
                circle.toDp()
            }
            Box(
                modifier = Modifier
                    .size(circleSize)
                    .clip(CircleShape)
                    .background(accent)
                    .then(
                        if (citation != null) {
                            Modifier
                                .nuiPointer()
                                .clickable(role = Role.Button) { onOpen(citation.url) }
                        } else {
                            Modifier
                        },
                    )
                    .semantics { contentDescription = "Source $number" },
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    number.toString(),
                    color = Color.White,
                    fontSize = fontSize,
                    lineHeight = fontSize,
                    fontWeight = FontWeight.Bold,
                    maxLines = 1,
                    softWrap = false,
                )
            }
        }
        builder.appendInlineContent(id, "[$number]")
    }
}

private class BuiltInline(
    val text: AnnotatedString,
    val inlineContent: Map<String, InlineTextContent>,
)

/**
 * Renders assistant Markdown as native Compose blocks: headings, paragraphs,
 * lists, quotes, fenced code, GFM tables and inline emphasis/links. When
 * [rendersCitations] is true, `[N]` markers become the same circular source
 * badges shown by the Apple client.
 */
@Composable
fun NuiMarkdown(
    source: String,
    modifier: Modifier = Modifier,
    citations: List<Citation> = emptyList(),
    rendersCitations: Boolean = false,
) {
    val tree = remember(source) {
        markdownParser.buildMarkdownTreeFromString(source.trimEnd())
    }
    val blocks = remember(tree) {
        tree.children.filter { it.type != MarkdownTokenTypes.EOL }
    }
    val uriHandler = LocalUriHandler.current
    val openCitation = remember(uriHandler) {
        { url: String -> uriHandler.openUri(url) }
    }
    SelectionContainer {
        Column(
            modifier = modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            blocks.forEach { block ->
                MarkdownBlock(
                    source,
                    block,
                    citations,
                    rendersCitations,
                    openCitation,
                )
            }
        }
    }
}

@Composable
private fun MarkdownBlock(
    source: String,
    node: ASTNode,
    citations: List<Citation>,
    rendersCitations: Boolean,
    onOpenCitation: (String) -> Unit,
) {
    val colors = LocalNuiColors.current
    val type = node.type
    when {
        type == MarkdownElementTypes.PARAGRAPH -> {
            InlineText(
                node.children,
                source,
                citations,
                rendersCitations,
                onOpenCitation,
            )
        }

        headingLevel(type) != null -> {
            val level = headingLevel(type) ?: 1
            val size = when (level) {
                1 -> 24.sp
                2 -> 20.sp
                3 -> 17.sp
                else -> 15.sp
            }
            InlineText(
                nodes = node.children,
                source = source,
                citations = citations,
                rendersCitations = rendersCitations,
                onOpenCitation = onOpenCitation,
                fontSize = size,
                lineHeight = (size.value * 1.3f).sp,
                fontWeight = if (level <= 2) FontWeight.Bold else FontWeight.SemiBold,
            )
        }

        type == MarkdownElementTypes.CODE_FENCE || type == MarkdownElementTypes.CODE_BLOCK -> {
            CodeBlock(source, node)
        }

        type == MarkdownElementTypes.BLOCK_QUOTE -> {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(IntrinsicSize.Min),
            ) {
                Box(
                    modifier = Modifier
                        .width(3.dp)
                        .fillMaxHeight()
                        .background(
                            colors.accent.copy(alpha = 0.55f),
                            RoundedCornerShape(2.dp),
                        ),
                )
                Spacer(Modifier.width(10.dp))
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    node.children.forEach { child ->
                        if (child.type != MarkdownTokenTypes.BLOCK_QUOTE &&
                            child.type != MarkdownTokenTypes.EOL
                        ) {
                            MarkdownBlock(
                                source,
                                child,
                                citations,
                                rendersCitations,
                                onOpenCitation,
                            )
                        }
                    }
                }
            }
        }

        type == MarkdownElementTypes.UNORDERED_LIST ||
            type == MarkdownElementTypes.ORDERED_LIST -> {
            MarkdownList(source, node, citations, rendersCitations, onOpenCitation)
        }

        type == GFMElementTypes.TABLE -> {
            MarkdownTable(
                source,
                node,
                citations,
                rendersCitations,
                onOpenCitation,
            )
        }

        type == MarkdownTokenTypes.HORIZONTAL_RULE -> {
            HorizontalDivider(thickness = 0.5.dp, color = colors.border)
        }

        type == MarkdownElementTypes.HTML_BLOCK -> {
            Text(
                node.getTextInNode(source).toString().trim(),
                fontFamily = FontFamily.Monospace,
                fontSize = 12.sp,
                color = colors.textMuted,
            )
        }

        node.children.isNotEmpty() -> {
            InlineText(
                node.children,
                source,
                citations,
                rendersCitations,
                onOpenCitation,
            )
        }
    }
}

@Composable
private fun InlineText(
    nodes: List<ASTNode>,
    source: String,
    citations: List<Citation>,
    rendersCitations: Boolean,
    onOpenCitation: (String) -> Unit,
    fontSize: TextUnit = 15.sp,
    lineHeight: TextUnit = 22.sp,
    fontWeight: FontWeight = FontWeight.Normal,
    color: Color = LocalNuiColors.current.text,
) {
    val colors = LocalNuiColors.current
    val openCitation by rememberUpdatedState(onOpenCitation)
    val built = remember(
        nodes,
        source,
        colors.accent,
        colors.accentText,
        colors.text,
        citations,
        rendersCitations,
    ) {
        val badges = if (rendersCitations) {
            CitationBadges(citations, colors.accent) { url -> openCitation(url) }
        } else {
            null
        }
        BuiltInline(
            buildInline(
                nodes = nodes,
                source = source,
                accent = colors.accentText,
                codeBackground = colors.text.copy(alpha = 0.08f),
                badges = badges,
            ),
            badges?.inlineContent.orEmpty(),
        )
    }
    Text(
        built.text,
        inlineContent = built.inlineContent,
        fontSize = fontSize,
        lineHeight = lineHeight,
        fontWeight = fontWeight,
        color = color,
    )
}

private fun buildInline(
    nodes: List<ASTNode>,
    source: String,
    accent: Color,
    codeBackground: Color,
    badges: CitationBadges? = null,
    base: SpanStyle = SpanStyle(),
): AnnotatedString = buildAnnotatedString {
    appendInline(
        this,
        nodes,
        source,
        accent,
        codeBackground,
        base,
        badges,
        allowCitations = true,
    )
}

private fun appendInline(
    builder: AnnotatedString.Builder,
    nodes: List<ASTNode>,
    source: String,
    accent: Color,
    codeBackground: Color,
    style: SpanStyle,
    badges: CitationBadges?,
    allowCitations: Boolean,
) {
    nodes.forEach { node ->
        when (node.type) {
            MarkdownTokenTypes.TEXT, MarkdownTokenTypes.WHITE_SPACE -> {
                val text = node.getTextInNode(source).toString()
                if (badges != null && allowCitations && text.contains('[')) {
                    appendWithCitations(builder, text, style, badges)
                } else {
                    builder.withStyle(style) {
                        append(text)
                    }
                }
            }

            MarkdownTokenTypes.EOL -> {
                builder.withStyle(style) { append(" ") }
            }

            MarkdownTokenTypes.HARD_LINE_BREAK -> {
                builder.withStyle(style) { append("\n") }
            }

            MarkdownElementTypes.STRONG -> {
                appendInline(
                    builder,
                    node.children,
                    source,
                    accent,
                    codeBackground,
                    style.merge(SpanStyle(fontWeight = FontWeight.Bold)),
                    badges,
                    allowCitations,
                )
            }

            MarkdownElementTypes.EMPH -> {
                appendInline(
                    builder,
                    node.children,
                    source,
                    accent,
                    codeBackground,
                    style.merge(SpanStyle(fontStyle = FontStyle.Italic)),
                    badges,
                    allowCitations,
                )
            }

            MarkdownElementTypes.CODE_SPAN -> {
                val code = node.children
                    .filter { it.type == MarkdownTokenTypes.TEXT }
                    .joinToString("") { it.getTextInNode(source).toString() }
                    .ifEmpty {
                        node.getTextInNode(source).toString().trim('`')
                    }
                builder.withStyle(
                    style.merge(
                        SpanStyle(
                            fontFamily = FontFamily.Monospace,
                            background = codeBackground,
                        ),
                    ),
                ) {
                    append(code)
                }
            }

            MarkdownElementTypes.INLINE_LINK,
            MarkdownElementTypes.FULL_REFERENCE_LINK,
            MarkdownElementTypes.SHORT_REFERENCE_LINK -> {
                val raw = node.getTextInNode(source).toString()
                val citationNumber = if (
                    node.type == MarkdownElementTypes.SHORT_REFERENCE_LINK &&
                    badges != null &&
                    allowCitations
                ) {
                    citationMarker.matchEntire(raw)
                        ?.groupValues
                        ?.get(1)
                        ?.toIntOrNull()
                        ?.takeIf { it > 0 }
                } else {
                    null
                }
                if (citationNumber != null) {
                    badges?.append(builder, citationNumber)
                } else {
                    val destination = findChild(node, MarkdownElementTypes.LINK_DESTINATION)
                        ?.getTextInNode(source)
                        ?.toString()
                    val label = findChild(node, MarkdownElementTypes.LINK_TEXT)
                    val linkStyle = style.merge(
                        SpanStyle(
                            color = accent,
                            textDecoration = TextDecoration.Underline,
                        ),
                    )
                    if (destination != null) {
                        builder.withLink(
                            LinkAnnotation.Url(
                                destination,
                                TextLinkStyles(style = linkStyle),
                            ),
                        ) {
                            appendInline(
                                this,
                                label?.children ?: node.children,
                                source,
                                accent,
                                codeBackground,
                                linkStyle,
                                badges,
                                allowCitations = false,
                            )
                        }
                    } else {
                        appendInline(
                            builder,
                            label?.children ?: node.children,
                            source,
                            accent,
                            codeBackground,
                            linkStyle,
                            badges,
                            allowCitations = false,
                        )
                    }
                }
            }

            MarkdownElementTypes.AUTOLINK,
            MarkdownTokenTypes.AUTOLINK,
            GFMTokenTypes.GFM_AUTOLINK -> {
                val url = node.getTextInNode(source).toString().trim('<', '>')
                val linkStyle = style.merge(
                    SpanStyle(
                        color = accent,
                        textDecoration = TextDecoration.Underline,
                    ),
                )
                if (url.startsWith("http")) {
                    builder.withLink(
                        LinkAnnotation.Url(url, TextLinkStyles(style = linkStyle)),
                    ) {
                        append(url)
                    }
                } else {
                    builder.withStyle(linkStyle) { append(url) }
                }
            }

            MarkdownElementTypes.IMAGE -> {
                val alt = findChild(node, MarkdownElementTypes.LINK_TEXT)
                    ?.getTextInNode(source)
                    ?.toString()
                    ?.trim('[', ']')
                    .orEmpty()
                builder.withStyle(style) {
                    append(alt.ifEmpty { "[image]" })
                }
            }

            MarkdownElementTypes.LINK_DESTINATION,
            MarkdownElementTypes.LINK_TITLE,
            MarkdownTokenTypes.LINK_ID,
            MarkdownTokenTypes.EXCLAMATION_MARK -> Unit

            else -> {
                if (node.children.isNotEmpty()) {
                    appendInline(
                        builder,
                        node.children,
                        source,
                        accent,
                        codeBackground,
                        style,
                        badges,
                        allowCitations,
                    )
                }
            }
        }
    }
}

private fun appendWithCitations(
    builder: AnnotatedString.Builder,
    text: String,
    style: SpanStyle,
    badges: CitationBadges,
) {
    var cursor = 0
    for (match in citationMarker.findAll(text)) {
        val number = match.groupValues[1].toIntOrNull()
        if (number == null || number <= 0) continue
        if (match.range.first > cursor) {
            builder.withStyle(style) {
                append(text.substring(cursor, match.range.first))
            }
        }
        badges.append(builder, number)
        cursor = match.range.last + 1
    }
    if (cursor < text.length) {
        builder.withStyle(style) { append(text.substring(cursor)) }
    }
}

private fun findChild(node: ASTNode, type: IElementType): ASTNode? =
    node.children.firstOrNull { it.type == type }

private fun headingLevel(type: IElementType): Int? = when (type) {
    MarkdownElementTypes.ATX_1, MarkdownElementTypes.SETEXT_1 -> 1
    MarkdownElementTypes.ATX_2, MarkdownElementTypes.SETEXT_2 -> 2
    MarkdownElementTypes.ATX_3 -> 3
    MarkdownElementTypes.ATX_4 -> 4
    MarkdownElementTypes.ATX_5 -> 5
    MarkdownElementTypes.ATX_6 -> 6
    else -> null
}

@Composable
private fun CodeBlock(source: String, node: ASTNode) {
    val colors = LocalNuiColors.current
    val language = node.children
        .firstOrNull { it.type == MarkdownTokenTypes.FENCE_LANG }
        ?.getTextInNode(source)
        ?.toString()
        ?.trim()
        .orEmpty()
    val code = node.children
        .filter {
            it.type == MarkdownTokenTypes.CODE_FENCE_CONTENT ||
                it.type == MarkdownTokenTypes.CODE_LINE
        }
        .joinToString("\n") { it.getTextInNode(source).toString() }
        .trimEnd()
    val clipboard = LocalClipboardManager.current
    val toast = LocalNuiToast.current
    val copiedMessage = stringResource(R.string.nui_copied_to_clipboard)
    val copyLabel = stringResource(R.string.nui_copy_code)

    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                language.ifBlank { "CODE" }.uppercase(),
                fontSize = 10.sp,
                color = colors.textFaint,
            )
            Spacer(Modifier.weight(1f))
            Row(
                modifier = Modifier
                    .clip(RoundedCornerShape(6.dp))
                    .nuiPointer().clickable(role = Role.Button) {
                        clipboard.setText(AnnotatedString(code))
                        toast.show(copiedMessage)
                    }
                    .padding(horizontal = 4.dp, vertical = 2.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(
                    Icons.Rounded.ContentCopy,
                    contentDescription = null,
                    modifier = Modifier.size(13.dp),
                    tint = colors.accentText,
                )
                Spacer(Modifier.width(4.dp))
                Text(
                    stringResource(R.string.nui_copy),
                    fontSize = 11.sp,
                    color = colors.accentText,
                )
            }
        }
        Surface(
            color = colors.surfaceMuted,
            shape = RoundedCornerShape(10.dp),
            modifier = Modifier.fillMaxWidth(),
        ) {
            Box(
                modifier = Modifier
                    .horizontalScroll(rememberScrollState())
                    .padding(12.dp),
            ) {
                Text(
                    code,
                    fontFamily = FontFamily.Monospace,
                    fontSize = 12.5.sp,
                    lineHeight = 18.sp,
                    color = colors.text,
                )
            }
        }
    }
}

@Composable
private fun MarkdownList(
    source: String,
    node: ASTNode,
    citations: List<Citation>,
    rendersCitations: Boolean,
    onOpenCitation: (String) -> Unit,
) {
    val colors = LocalNuiColors.current
    val items = node.children.filter { it.type == MarkdownElementTypes.LIST_ITEM }
    val ordered = node.type == MarkdownElementTypes.ORDERED_LIST
    val start = node.children
        .firstOrNull { it.type == MarkdownTokenTypes.LIST_NUMBER }
        ?.getTextInNode(source)
        ?.toString()
        ?.trim()
        ?.dropLast(1)
        ?.toIntOrNull()
        ?: 1

    Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
        items.forEachIndexed { index, item ->
            Row(modifier = Modifier.fillMaxWidth()) {
                Text(
                    if (ordered) "${start + index}." else "•",
                    modifier = Modifier.width(22.dp),
                    fontSize = 14.sp,
                    lineHeight = 22.sp,
                    textAlign = TextAlign.End,
                    color = colors.textMuted,
                )
                Spacer(Modifier.width(6.dp))
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    item.children.forEach { child ->
                        if (child.type != MarkdownTokenTypes.LIST_BULLET &&
                            child.type != MarkdownTokenTypes.LIST_NUMBER &&
                            child.type != MarkdownTokenTypes.EOL &&
                            child.type != MarkdownTokenTypes.WHITE_SPACE
                        ) {
                            MarkdownBlock(
                                source,
                                child,
                                citations,
                                rendersCitations,
                                onOpenCitation,
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun MarkdownTable(
    source: String,
    node: ASTNode,
    citations: List<Citation>,
    rendersCitations: Boolean,
    onOpenCitation: (String) -> Unit,
) {
    val colors = LocalNuiColors.current
    val header = node.children
        .firstOrNull { it.type == GFMElementTypes.HEADER }
        ?.children
        ?.filter { it.type == GFMTokenTypes.CELL }
        .orEmpty()
    val rows = node.children
        .filter { it.type == GFMElementTypes.ROW }
        .map { row ->
            row.children.filter { it.type == GFMTokenTypes.CELL }
        }
    val shape = RoundedCornerShape(8.dp)
    val clipboard = LocalClipboardManager.current
    val toast = LocalNuiToast.current
    val copyLabel = stringResource(R.string.nui_copy_table)
    val copiedMessage = stringResource(R.string.nui_copied_to_clipboard)
    val copyText = (listOf(header) + rows).joinToString("\n") { cells ->
        cells.joinToString("\t") { cell ->
            buildInline(
                nodes = cell.children,
                source = source,
                accent = colors.accentText,
                codeBackground = colors.text.copy(alpha = 0.08f),
            ).text
        }
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .border(0.5.dp, colors.border, shape)
            .padding(1.dp),
    ) {
        if (header.isNotEmpty()) {
            TableRow(
                header,
                source,
                citations,
                rendersCitations,
                onOpenCitation,
                header = true,
                trailing = {
                    Box(
                        modifier = Modifier
                            .size(32.dp)
                            .clip(CircleShape)
                            .nuiPointer().clickable(role = Role.Button) {
                                clipboard.setText(AnnotatedString(copyText))
                                toast.show(copiedMessage)
                            }
                            .semantics { contentDescription = copyLabel },
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            Icons.Rounded.ContentCopy,
                            contentDescription = null,
                            modifier = Modifier.size(14.dp),
                            tint = colors.textMuted,
                        )
                    }
                },
            )
        }
        rows.forEach { cells ->
            HorizontalDivider(thickness = 0.5.dp, color = colors.border)
            TableRow(
                cells,
                source,
                citations,
                rendersCitations,
                onOpenCitation,
                header = false,
            )
        }
    }
}

@Composable
private fun TableRow(
    cells: List<ASTNode>,
    source: String,
    citations: List<Citation>,
    rendersCitations: Boolean,
    onOpenCitation: (String) -> Unit,
    header: Boolean,
    trailing: (@Composable () -> Unit)? = null,
) {
    val colors = LocalNuiColors.current
    val openCitation by rememberUpdatedState(onOpenCitation)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(if (header) colors.surfaceMuted else Color.Transparent),
    ) {
        cells.forEach { cell ->
            val built = remember(
                cell,
                source,
                colors.accent,
                colors.accentText,
                colors.text,
                citations,
                rendersCitations,
            ) {
                val badges = if (rendersCitations) {
                    CitationBadges(citations, colors.accent) { url -> openCitation(url) }
                } else {
                    null
                }
                BuiltInline(
                    buildInline(
                        nodes = cell.children,
                        source = source,
                        accent = colors.accentText,
                        codeBackground = colors.text.copy(alpha = 0.08f),
                        badges = badges,
                    ),
                    badges?.inlineContent.orEmpty(),
                )
            }
            Text(
                built.text,
                inlineContent = built.inlineContent,
                modifier = Modifier
                    .weight(1f)
                    .padding(horizontal = 8.dp, vertical = 6.dp),
                fontSize = 13.sp,
                lineHeight = 18.sp,
                fontWeight = if (header) FontWeight.SemiBold else FontWeight.Normal,
                color = colors.text,
            )
        }
        if (trailing != null) {
            trailing()
        } else {
            Spacer(Modifier.width(32.dp))
        }
    }
}
