package app.iduanju.tg

import android.net.Uri
import app.iduanju.IdjApp
import app.iduanju.core.tg.TDFileRef
import coil.ImageLoader
import coil.decode.DataSource
import coil.decode.ImageSource
import coil.fetch.FetchResult
import coil.fetch.Fetcher
import coil.fetch.SourceResult
import coil.request.Options
import okio.FileSystem
import okio.Path.Companion.toOkioPath

/** Coil fetcher for `tdfile://<fileId>` photos & video thumbnails downloaded lazily via TDLib. */
class TDLibImageFetcher(private val ref: String) : Fetcher {
    override suspend fun fetch(): FetchResult {
        val file = IdjApp.instance.tdlib.file(ref, userDownload = false)
        return SourceResult(
            source = ImageSource(file = file.toOkioPath(), fileSystem = FileSystem.SYSTEM),
            mimeType = null,
            dataSource = DataSource.DISK,
        )
    }

    class Factory : Fetcher.Factory<Uri> {
        override fun create(data: Uri, options: Options, imageLoader: ImageLoader): Fetcher? =
            if (data.scheme.equals(TDFileRef.SCHEME, ignoreCase = true)) TDLibImageFetcher(data.toString()) else null
    }
}
