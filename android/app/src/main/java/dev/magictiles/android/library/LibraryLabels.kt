package dev.magictiles.android.library

import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalConfiguration
import dev.magictiles.android.settings.MagicStrings

private val additionalRu=mapOf(
    "Could not update this offline copy." to "Не удалось изменить офлайн-копию.",
    "ARTIST PROFILE" to "ПРОФИЛЬ ИСПОЛНИТЕЛЯ",
    "Check the exact album in Deezer. This sends only the album and artist names; it does not contact Telegram." to "Проверка точного альбома в Deezer отправляет только название альбома и имя исполнителя. Запрос в Telegram не отправляется.",
    "Verified album order" to "Проверенный порядок треков",
    "Send this album link to the configured Telegram bot for missing tracks. No paid downloads or channel joins." to "Чтобы загрузить недостающие треки, отправим ссылку на альбом выбранному боту Telegram. Без платных загрузок и подписок на каналы.",
    "Connect Telegram and choose a music bot in Sources first." to "Сначала подключите Telegram и выберите музыкального бота в разделе «Источники».",
    "Checking for tracks already on this device" to "Поиск уже сохранённых треков",
    "Saving verified album tracks" to "Сохранение проверенных треков альбома",
    "Could not verify or download this album." to "Не удалось проверить или скачать альбом.",
    "Verify album" to "Проверить альбом",
    "Telegram will receive the track title and artist. Only an exact, saveable match will be imported." to "Бот Telegram получит название трека и имя исполнителя. Импортируется только точная версия, которую разрешено сохранить.",
    "Checking the Telegram catalog" to "Проверка каталога Telegram",
    "Waiting for the selected recording" to "Ожидание выбранной записи",
    "Downloading the verified recording" to "Загрузка проверенной записи",
    "No unambiguous saveable version was returned." to "Бот не вернул однозначную версию, которую можно сохранить.",
    "Could not import this Telegram recording." to "Не удалось импортировать запись из Telegram.",
    "Recording saved in your library." to "Запись сохранена в медиатеке.",
    "Playlist order" to "Порядок плейлиста","Offline add to queue" to "Добавить в очередь","Offline play next" to "Воспроизвести следующим",
    "Split artist & title" to "Разделить исполнителя и название",
    "The online artist profile looks up this artist on iTunes, Wikipedia and Deezer." to "Для онлайн-профиля имя исполнителя будет отправлено в iTunes, Википедию и Deezer.",
    "View artist profile" to "Открыть профиль исполнителя","Could not load catalog" to "Не удалось загрузить каталог","In your library" to "В медиатеке","Top songs" to "Популярные треки",
    "Similar artists" to "Похожие исполнители","Show less" to "Свернуть","Could not open link" to "Не удалось открыть ссылку","Change cover" to "Изменить обложку","Restore cover" to "Вернуть обложку",
    "Online lookup sends the title, artist, album and duration to the selected service." to "Для поиска в выбранный сервис отправляются название, исполнитель, альбом и длительность.",
    "iTunes cover" to "Обложка iTunes","LRCLIB lyrics" to "Текст LRCLIB","Import text or LRC" to "Импорт TXT / LRC",
    "Filter by source" to "Отбор по источнику","All sources" to "Все источники","Local" to "Локальные","Archive" to "Архив","Cloud" to "Облако",
    "On-device transcription uses a locally installed speech model. No audio is uploaded." to "Распознавание выполняется установленной на устройстве речевой моделью. Аудио не отправляется в сеть.",
    "Recognizing lyrics locally" to "Распознавание на устройстве","Review the draft before saving." to "Проверьте черновик перед сохранением.","Recognize lyrics locally" to "Распознать текст на устройстве","Synchronize lyrics locally" to "Синхронизировать текст на устройстве",
    "Music library" to "Медиатека","Playlists" to "Плейлисты","Artists" to "Исполнители","Albums" to "Альбомы","Songs" to "Треки","Favorites" to "Избранное","Wave" to "Волна",
    "Recently Added" to "Недавно добавленные","Title" to "Название","Artist" to "Исполнитель","Album" to "Альбом","Genre" to "Жанр","Year" to "Год",
    "Queue" to "Очередь","Date added" to "Дата добавления","Duration" to "Длительность","Reverse order" to "Обратный порядок",
    "Import audio" to "Импорт аудио","Importing" to "Импорт","Imported" to "Импортировано","Could not import audio" to "Не удалось импортировать аудио",
    "No albums" to "Нет альбомов","Albums appear when you import music." to "Импортируйте музыку, чтобы увидеть альбомы.",
    "No artists" to "Нет исполнителей","Artists appear when you import music." to "Импортируйте музыку, чтобы увидеть исполнителей.",
    "Use + to create a playlist or folder." to "Нажмите +, чтобы создать плейлист или папку.","No tracks" to "Нет треков",
    "Import audio or find music online." to "Импортируйте аудиофайл или найдите музыку в сети.",
    "Try another title, artist or album." to "Попробуйте другое название, исполнителя или альбом.",
    "Only the imported copy is deleted. Your original file is kept." to "Удалится только импортированная копия. Исходный файл останется на месте.",
    "Playlists and subfolders will be moved up one level." to "Плейлисты и вложенные папки будут перенесены на уровень выше.",
    "The songs stay in your library." to "Треки останутся в медиатеке.","Your Wave" to "Ваша Волна","Discover a mix from your library." to "Персональный микс из вашей медиатеки.",
    "Import songs to hear your local Wave." to "Импортируйте треки, чтобы включить локальную Волну.","Reset hidden tracks" to "Вернуть скрытые треки",
    "Find music online" to "Найти музыку в сети","More like this" to "Больше похожих","Not for me" to "Не моё","Up next" to "Далее","Any" to "Любое","Joy" to "Радость",
    "Sad" to "Грусть","Calm" to "Спокойствие","Energy" to "Энергия","tracks" to "тр.","Unfavorite" to "Убрать из избранного",
    "Move to folder" to "Переместить в папку","New folder" to "Новая папка","Move up" to "Выше","Move down" to "Ниже","Remove from playlist" to "Убрать из плейлиста",
    "Delete song" to "Удалить трек","Edit metadata" to "Редактировать данные","Something went wrong" to "Не удалось выполнить действие"
)
@Composable internal fun libraryLabels():(String)->String{
    val c=LocalContext.current;val language=LocalConfiguration.current.locales[0].language
    return remember(c,language){{key:String->val original=MagicStrings.translate(c,key,language);if(language=="ru"&&original==key)additionalRu[key]?:original else original}}
}
