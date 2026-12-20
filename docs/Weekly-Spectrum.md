# Weekly Spectrum • аудит перед переносом

Основа — main 63c5c4c51e0a5920a76788985ac1d1fce818d152. Справочник MAGIC_TILES_DESIGN_REFERENCE фиксирует более ранний снимок 9652ee8. Реальные точки входа сверены с Native. Три документа Weekly_Spectrum, Weekly_iOS_18, Weekly_iOS_26 содержат общую разметку и сценарий. data-ui выбирает правила s, c, g. Сопоставление ниже описывает цель переноса, а не результаты испытаний.

| Элементы HTML, включая динамические | Компонент и поведение в приложении |
|---|---|
| app, wall, base, home, homeHeader, pageTitle, backHome, homeList | Настройки и ProfileView. Учитывать Safe Area, поворот, возврат, уменьшение движения |
| profile, banner, space, profileLink, linkName, heroFace, face | Штатный профиль, оформление и ProfileAvatar. Сохранять фото, псевдоним, переход к полному профилю |
| hinge, pull, tabSkin, tabLabel, levels, grip | WeeklyReveal. Светлая вкладка 148 pt, подсказка, нажать или тянуть, при открытии заменить на ручку |
| reveal, mini, miniFace, recapTitle, shut | Тот же аватар движется в шапку 36 pt. Порог 60/59 pt, скорость, обратный свайп, пружина, фокус |
| recap, scroller, recapBody, footnote | WeeklyReport. Край следует пальцу, подложка гаснет. Одна колонка, две в низком альбомном окне. Источник данных — локальная история |
| settings, skins, marker, prefGroup, compare, hours, motion, switch | MusicAppearanceChoices и WeeklySettings. Общая тема, три сохраняемых флага, приоритет системного Reduce Motion |
| account, metrics, personal, trackLine | ProfileSummary и первая тройка недели с реальными обложками |
| songs, player, dock, data-view, data-sample, data-skip, play, sound | Существующие библиотека, навигация, OfflinePlayback, очередь, воспроизведение и переключение. Демозвук, tracksData и samplesData заменяются библиотекой |
| datebar, data-step, weekLabel | WeeklyReport. Стрелки с границами, календарь, смена недели со сдвигом и сбросом позиции |
| popup, picker, dates, data-week, check | WeeklyPicker. Новые сверху, обложка, диапазон, время, исполнитель, выбранная неделя, закрыть по фону или крестиком |
| ticket, ticketMain, label, big, hours, delta, out/fall/flat | WeeklyTicket. Счётчик 630 мс, часы или минуты, изменение или число треков |
| reel, sleeve.back, record, sleeve.front | WeeklyReel. Две обложки, винил и цвет лейбла, смещения и задержки отдельно для тем |
| ticketBase, pair, watch | Прослушивания, уникальные треки и открытие истории. У Spectrum линия отрыва и вырезы |
| activity, blockHead, chartModes, marker, changeChart | WeeklyDays. Общий выбор дня для трёх представлений, начальное значение — лучший день |
| chartInfo, dayHint, graph, column, weekday, chartLegend | Семь значений, засечки прошлой недели, полосы Spectrum, скругления Classic, кривая, точки и заливка Liquid. Касание и протягивание |
| ring, arcs, ringKey, legend, центр | Семь долей, проценты, выбор углом или кнопкой, раскрытие и подсветка |
| таблица по дням, строки, итог | Время, разница, прослушивания, активная строка и итог |
| leaders, kinds, table, rank, change, numCell, sort, meter | WeeklyTop. Треки, артисты, альбомы. Сортировка в обе стороны, места, изменение и обложки |
| track, trackLine, trackText, expand, detail, detailGrid, more | Раскрыть одну строку, лучший день и семь столбиков, пять строк или все, сохранение видимости |
| routine, heat, heatText, heatgrid, cells, marked, heatX/Y, heatDetail | WeeklyHours. Пик, 7×24, выделение касанием или движением, интервал и минуты, 00/06/12/18/24 |
| story, storyTop, ticks, storyTools, storyDate, pause, end, zone, sceneFoot, sceneSteps | WeeklyStories. Прогресс, пауза, удержание, назад, вперёд, закрыть, возврат после пятого кадра |
| scene, sceneBg, sceneLabel, enormous, reel | 1. Минуты, винил и обложки на градиенте |
| portrait, scenePortrait | 2. Артист, время и доля недели |
| songCover | 3. Самый повторяемый трек, обложка, артист, число прослушиваний |
| storyBars, best | 4. Лучший день, семь столбцов, время и лидер |
| miniTop, frow | 5. Пятёрка с порядковыми номерами, временем и общим итогом |
| shareStory, storyCanvas, savePanel, saveTitle, closeSave, cleanStory, saveNote, retryShare, downloadStory | WeeklyStoryExport. Чистый текущий кадр 1080×1920, предпросмотр, системная отправка, PNG и добавление в Фото |
| notice, aria-*, focus, Escape, стрелки | VoiceOver, кнопки, действия для изменения значений, возврат из модальных окон |
| lite, скрытая статическая копия при выключенном JS | Удаляется самим макетом при запуске. Нативный интерфейс доступен без JavaScript |

Базу SpectrumStatistics.sqlite следует вести вне каталога треков и жизненного цикла представлений. Место регистрации — транспорт плеера. Статистика игр, Adaptive, Phonon и сетевой протокол остаются самостоятельными. Списки исходников сборки задаёт Scripts/ios-swift-sources.txt. Нативные проверки выполняются на macOS.
