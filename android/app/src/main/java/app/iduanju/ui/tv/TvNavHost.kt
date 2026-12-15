package app.iduanju.ui.tv

import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.navigation.NavHostController
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.navArgument
import app.iduanju.ui.tv.detail.TvDetailScreen
import app.iduanju.ui.tv.discover.TvDiscoverScreen
import app.iduanju.ui.tv.home.TvHomeScreen
import app.iduanju.ui.tv.mine.TvCollectionScreen
import app.iduanju.ui.tv.mine.TvFavoritesScreen
import app.iduanju.ui.tv.mine.TvHistoryScreen
import app.iduanju.ui.tv.mine.TvMineScreen
import app.iduanju.ui.tv.player.TvPlayerScreen
import app.iduanju.ui.tv.search.TvSearchScreen
import app.iduanju.ui.tv.sources.TvSourcesScreen
import app.iduanju.ui.tv.sync.TvSyncScreen

private const val PLAYER_LINE_ARG = "line"

internal fun tvPlayerRoute(seriesId: String, episode: Int, lineId: String?): String =
    app.iduanju.ui.Routes.player(seriesId, episode) +
        (lineId?.let { "?$PLAYER_LINE_ARG=${android.net.Uri.encode(it)}" } ?: "")

private const val TRANSITION_MS = 160

/** 电视端独立 NavHost：一级 Tab 保存 / 恢复状态，二级页压栈；detail / player 复用 ui/Routes.kt 的路由格式。 */
@Composable
fun TvNavHost(nav: NavHostController, modifier: Modifier = Modifier) {
    val legacy = android.os.Build.VERSION.SDK_INT <= android.os.Build.VERSION_CODES.M
    androidx.compose.runtime.CompositionLocalProvider(app.iduanju.ui.tv.focus.LocalTvNavigate provides { nav.navigate(it) }) {
    val isTabSwitch: androidx.compose.animation.AnimatedContentTransitionScope<androidx.navigation.NavBackStackEntry>.() -> Boolean = {
        initialState.destination.route in TvRoutes.TABS && targetState.destination.route in TvRoutes.TABS
    }
    NavHost(
        navController = nav,
        startDestination = TvRoutes.HOME,
        modifier = modifier,
        enterTransition = { if (legacy || isTabSwitch()) androidx.compose.animation.EnterTransition.None else fadeIn(tween(TRANSITION_MS)) },
        exitTransition = { if (legacy || isTabSwitch()) androidx.compose.animation.ExitTransition.None else fadeOut(tween(TRANSITION_MS)) },
        popEnterTransition = { if (legacy || isTabSwitch()) androidx.compose.animation.EnterTransition.None else fadeIn(tween(TRANSITION_MS)) },
        popExitTransition = { if (legacy || isTabSwitch()) androidx.compose.animation.ExitTransition.None else fadeOut(tween(TRANSITION_MS)) },
    ) {
        composable(TvRoutes.HOME) { TvHomeScreen() }
        composable(TvRoutes.SEARCH) { TvSearchScreen() }
        composable(TvRoutes.DISCOVER) { TvDiscoverScreen() }
        composable(TvRoutes.MINE) { TvMineScreen() }
        composable(TvRoutes.HISTORY) { TvHistoryScreen() }
        composable(TvRoutes.FAVORITES) { TvFavoritesScreen() }
        composable(TvRoutes.SOURCES) { TvSourcesScreen() }
        composable(TvRoutes.SYNC) { TvSyncScreen() }
        composable(TvRoutes.COLLECTION, arguments = listOf(navArgument("title") { type = NavType.StringType }, navArgument("ids") { type = NavType.StringType })) { entry ->
            val args = requireNotNull(entry.arguments)
            val ids = args.getString("ids").orEmpty().split(',').filter { it.isNotBlank() }
            TvCollectionScreen(args.getString("title").orEmpty(), ids)
        }
        composable(TvRoutes.DETAIL, arguments = listOf(navArgument("sid") { type = NavType.StringType })) { entry ->
            TvDetailScreen(seriesId = entry.arguments?.getString("sid").orEmpty())
        }
        composable(
            "${TvRoutes.PLAYER}?$PLAYER_LINE_ARG={$PLAYER_LINE_ARG}",
            arguments = listOf(
                navArgument("sid") { type = NavType.StringType },
                navArgument("ep") { type = NavType.IntType },
                navArgument(PLAYER_LINE_ARG) { type = NavType.StringType; nullable = true; defaultValue = null },
            ),
        ) { entry ->
            TvPlayerScreen(
                seriesId = entry.arguments?.getString("sid").orEmpty(),
                startEp = entry.arguments?.getInt("ep") ?: 0,
                lineId = entry.arguments?.getString(PLAYER_LINE_ARG),
            )
        }
    }
    }
}
