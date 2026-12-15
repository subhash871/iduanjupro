package app.iduanju.ui.tv.search

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import app.iduanju.IdjApp
import app.iduanju.ui.Routes
import app.iduanju.ui.theme.IdjThemeColors
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.onPreviewKeyEvent
import app.iduanju.ui.tv.TvKey
import app.iduanju.ui.tv.TvRoutes
import app.iduanju.ui.tv.TvKeys
import app.iduanju.ui.tv.components.LocalTvOverlayHost
import app.iduanju.ui.tv.focus.LocalTvCatchAll
import app.iduanju.ui.tv.focus.LocalTvHooks
import app.iduanju.ui.tv.focus.LocalTvRegistry
import app.iduanju.ui.tv.focus.LocalTvNavigate
import app.iduanju.ui.tv.focus.TvPage
import app.iduanju.ui.tv.focus.TvPageKeys
import app.iduanju.ui.tv.focus.TvPageShell
import app.iduanju.ui.tv.source.TvSource
import app.iduanju.ui.tv.source.TvSourceRepo
import app.iduanju.ui.tv.theme.TvDimens
import kotlinx.coroutines.launch

private const val DEFAULT_PLACEHOLDER = "搜索短剧 / 演员"
private const val SIDE_WIDTH_DP = 256

/**
 * 搜索 Tab（原型 search.js）：左栏输入框、屏幕键盘和联想，右栏秒选片源条 + 落地页 / 实时结果。
 * 中文输入用系统输入法加联想（开发说明 §8 第 3 条）；历史搜索、搜索发现、秒选片源沿用原型。
 */
@Composable
fun TvSearchScreen(vm: TvSearchState = viewModel()) {
    val app = IdjApp.instance
    val sources = remember(app.plugins.plugins.toList(), app.cms.adultUnlocked) { TvSourceRepo.enabled() }
    val navigate = LocalTvNavigate.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val open: (String) -> Unit = { vm.rememberQuery(); navigate(Routes.detail(it)) }
    LaunchedEffect(sources) { vm.loadHot(sources) }
    SearchAutoSubmit(vm, sources)
    TvPage(routeKey = TvRoutes.SEARCH, initialFocus = { FIRST_SEARCH_KEY }) {
        SearchEditingKeys(vm)
        TvPageShell {
            BoxWithConstraints(Modifier.fillMaxWidth().onPreviewKeyEvent { handleSearchKeyboardEvent(vm, it) }) {
                if (maxWidth >= 680.dp) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(TvDimens.spaceXxl)) {
                        SearchSide(vm, sources, vm::submit, Modifier.width(SIDE_WIDTH_DP.dp))
                        SearchMain(vm, sources, open, Modifier.weight(1f)) { scope.launch { vm.search(sources, more = true) } }
                    }
                } else {
                    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(TvDimens.spaceXl)) {
                        SearchSide(vm, sources, vm::submit, Modifier.fillMaxWidth())
                        SearchMain(vm, sources, open, Modifier.fillMaxWidth()) { scope.launch { vm.search(sources, more = true) } }
                    }
                }
            }
        }
    }
}

@Composable
private fun SearchSide(vm: TvSearchState, sources: List<TvSource>, onSubmit: () -> Unit, modifier: Modifier = Modifier) {
    CompositionLocalProvider(LocalTvCatchAll provides SEARCH_SIDE) {
        Column(modifier) {
            SearchField(vm, placeholderFor(vm.activeSource(sources), sources.size), onSubmit)
            SearchKeyboard(onEdit = { vm.query = applySearchKey(vm.query, it) })
            Text("选中搜索框后按 OK 输入中文", color = IdjThemeColors.secondary, fontSize = TvDimens.textSmall, modifier = Modifier.padding(top = TvDimens.spaceSm))
            SearchSuggestions(vm.currentSuggestions(sources)) { vm.query = it }
        }
    }
}

@Composable
private fun SearchMain(vm: TvSearchState, sources: List<TvSource>, open: (String) -> Unit, modifier: Modifier, onMore: () -> Unit) {
    CompositionLocalProvider(LocalTvCatchAll provides SEARCH_MAIN) {
        Column(modifier) {
            SearchSourceStrip(vm, sources)
            SearchContent(vm, sources, open, onMore)
        }
    }
}

@Composable
private fun SearchContent(vm: TvSearchState, sources: List<TvSource>, open: (String) -> Unit, onMore: () -> Unit) {
    val host = LocalTvOverlayHost.current
    if (vm.query.isNotBlank()) { SearchResults(vm, sources, onOpen = open, onMore = onMore); return }
    SearchLanding(vm, onPick = { vm.query = it }, onOpen = open, onClearHistory = { confirmClearHistory(host) })
}

/** 清空历史搜索需要确认（原型 confirmClearHistory）。 */
private fun confirmClearHistory(host: app.iduanju.ui.tv.components.TvOverlayHost) {
    host.confirm(title = "删除全部历史搜索？", message = "删除后无法恢复，搜索发现与实时排行不受影响。", confirmLabel = "全部删除") { IdjApp.instance.library.clearSearch() }
}

/** 输入法打开时：返回键收起输入法并回到搜索框（输入法自己消费的返回不会到这里），方向键交给输入框。 */
@Composable
private fun SearchEditingKeys(vm: TvSearchState) {
    val hooks = LocalTvHooks.current
    val registry = LocalTvRegistry.current
    val keyboard = LocalSoftwareKeyboardController.current
    hooks.isTextInputActive = vm.isEditing
    DisposableEffect(Unit) {
        onDispose { hooks.isTextInputActive = false }
    }
    var shouldRestoreField by remember { mutableStateOf(false) }
    TvPageKeys { event ->
        if (!vm.isEditing || !TvKeys.isKeyDown(event)) return@TvPageKeys false
        if (TvKeys.from(event) != TvKey.Back) return@TvPageKeys false
        vm.isEditing = false
        true
    }
    LaunchedEffect(vm.isEditing) {
        if (vm.isEditing) shouldRestoreField = true
        else if (shouldRestoreField) {
            shouldRestoreField = false
            keyboard?.hide()
            registry.requestFocus(FIELD_KEY)
        }
    }
}

private fun handleSearchKeyboardEvent(vm: TvSearchState, event: KeyEvent): Boolean {
    if (vm.isEditing || !TvKeys.isKeyDown(event)) return false
    if (event.isAltPressed || event.isCtrlPressed || event.isMetaPressed) return false
    val codePoint = event.nativeKeyEvent.unicodeChar
    val label = when {
        event.key == Key.Backspace && vm.query.isNotEmpty() -> SEARCH_BACKSPACE
        codePoint in '0'.code..'9'.code || codePoint in 'A'.code..'Z'.code || codePoint in 'a'.code..'z'.code ->
            codePoint.toChar().uppercaseChar().toString()
        else -> return false
    }
    vm.query = applySearchKey(vm.query, label)
    return true
}

/** 原版占位：选定片源时为「搜索 X（共 N 个片源）」。 */
private fun placeholderFor(source: TvSource?, count: Int): String =
    if (source != null) "搜索 ${source.name}（共 $count 个片源）" else DEFAULT_PLACEHOLDER
