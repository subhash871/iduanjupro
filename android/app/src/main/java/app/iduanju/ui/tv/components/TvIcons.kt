package app.iduanju.ui.tv.components

import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Forward
import androidx.compose.material.icons.filled.Replay
import androidx.compose.material.icons.filled.Apps
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.CloudDownload
import androidx.compose.material.icons.filled.CloudOff
import androidx.compose.material.icons.filled.CloudUpload
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Dns
import androidx.compose.material.icons.filled.Extension
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.FilePresent
import androidx.compose.material.icons.filled.FilterList
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.Hd
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.Key
import androidx.compose.material.icons.filled.Link
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.SettingsBackupRestore
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.Speed
import androidx.compose.material.icons.filled.Sync
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/** 原型 js/ui/icons.js 中的图标集合，映射为 Material Icons。 */
enum class TvIcon(val vector: ImageVector) {
    Home(Icons.Filled.Home),
    Search(Icons.Filled.Search),
    Grid(Icons.Filled.GridView),
    Person(Icons.Filled.Person),
    Play(Icons.Filled.PlayArrow),
    Pause(Icons.Filled.Pause),
    Heart(Icons.Filled.Favorite),
    HeartOutline(Icons.Filled.FavoriteBorder),
    Replay(Icons.Filled.Replay),
    Forward(Icons.AutoMirrored.Filled.Forward),
    ChevronRight(Icons.Filled.ChevronRight),
    Delete(Icons.Filled.Delete),
    Refresh(Icons.Filled.Refresh),
    Close(Icons.Filled.Close),
    Check(Icons.Filled.Check),
    Speed(Icons.Filled.Speed),
    Quality(Icons.Filled.Hd),
    Episodes(Icons.Filled.Apps),
    Folder(Icons.Filled.Folder),
    Bolt(Icons.Filled.Bolt),
    Movie(Icons.Filled.Movie),
    Dns(Icons.Filled.Dns),
    History(Icons.Filled.History),
    Extension(Icons.Filled.Extension),
    Link(Icons.Filled.Link),
    File(Icons.Filled.FilePresent),
    Filter(Icons.Filled.FilterList),
    SkipNext(Icons.Filled.SkipNext),
    CloudUpload(Icons.Filled.CloudUpload),
    CloudDownload(Icons.Filled.CloudDownload),
    CloudOff(Icons.Filled.CloudOff),
    Sync(Icons.Filled.Sync),
    Key(Icons.Filled.Key),
    Restore(Icons.Filled.SettingsBackupRestore),
}

private val DefaultIconSize = 16.dp

/** 装饰性图标，默认 16dp（原型 --icon-size 2rem 的一半视觉量级，电视端按控件尺寸取值）。 */
@Composable
fun TvIconView(icon: TvIcon, modifier: Modifier = Modifier, tint: Color = Color.Unspecified, size: Dp = DefaultIconSize) {
    Icon(icon.vector, contentDescription = null, tint = tint, modifier = modifier.size(size))
}
