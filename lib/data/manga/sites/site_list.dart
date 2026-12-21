
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../models/manga/manga.dart';
import '../../app_settings.dart';

import 'blogger.dart';
import 'custom_sites.dart';
import 'fixed_picture.dart';
import 'gigaviewer.dart';
import 'madara.dart';
import 'manga_site.dart';
import 'mangadex.dart';
import 'mangahub.dart';
import 'mangaplus.dart';
import 'more_sites.dart';
import 'next_sites.dart';
import 'one_series.dart';
import 'selector_site.dart';
import 'themesia.dart';

String _q(String s) => Uri.encodeQueryComponent(s);

List<MangaSite> _ownSites() => [
      MangaDex('en', 'en'),
      MangaPark(),
      SelectorSite(
        'Asura Scans',
        'https://asurascans.com',
        'en',
        listUrls: {'Latest': (p) => 'https://asurascans.com/browse?page=$p'},
        searchUrl: (q, p) => 'https://asurascans.com/browse?search=${_q(q)}&page=$p',
        seriesLink: RegExp(r'^https://asurascans\.com/comics/[^/?#]+$'),
        rows: 'a[data-astro-prefetch][href*="/chapter/"]',
        rowTitle: 'span.font-medium',
        images: 'img[data-page-index]',
        coverSel: 'img[alt][src*="cover"], main img',
      ),
      FlameComics(),
      MangaBats(),
      MangaBats(name: 'MangaNato', base: 'https://www.manganato.gg'),
      TanstackComic('Vortex Scans', 'https://vortexscans.org', 'en'),
      TanstackComic('Hive Toons', 'https://hivetoons.org', 'en'),
      TanstackComic('Hijala', 'https://en-hijala.com', 'en'),
      TanstackComic('Azora', 'https://azorafly.com', 'ar'),
      RscComic('Drake Comic', 'https://drakecomic.net', 'en'),
      RscComic('Kayn Scans', 'https://kaynscans.com', 'en'),
      QiManga(),
      LivewireComic('Art Lapsa', 'https://artlapsa.com', 'en'),
      LivewireComic('Kitsune Dawn', 'https://kitsunedawn.com', 'en'),
      LivewireComic('Rithar Scans', 'https://ritharscans.com', 'en'),
      SelectorSite(
        'LeerCapitulo',
        'https://www.leercapitulo.co',
        'es',
        listUrls: {'Latest': (p) => 'https://www.leercapitulo.co/'},
        searchUrl: (q, p) => 'https://www.leercapitulo.co/search?q=${_q(q)}',
        seriesLink: RegExp(r'^https://www\.leercapitulo\.co/manga/[^/]+/[^/]+/?$'),
        rows: '#chapterList a.lc-chapter-row',
        rowTitle: 'span.n',
        images: '#page_img img, .comic_wraCon img',
        titleSel: 'h1.h3, h1',
      ),
      MangaHubSite('1Manga', 'https://1manga.co'),
      MangaHubSite('MangaFox.fun', 'https://mangafox.fun'),
      MangaHubSite('MangaHere.onl', 'https://mangahere.onl'),
      MangaHubSite('MangaHub.us', 'https://mangahub.us'),
      MangaHubSite('MangaKakalot.fun', 'https://mangakakalot.fun'),
      MangaHubSite('MangaNel.me', 'https://manganel.me'),
      MangaHubSite('MangaOnline.fun', 'https://mangaonline.fun'),
      MangaHubSite('MangaPanda.onl', 'https://mangapanda.onl'),
      MangaHubSite('MangaReader.site', 'https://mangareader.site'),
      MangaHubSite('MangaToday.fun', 'https://mangatoday.fun'),
      MangaHubSite('OneManga.info', 'https://onemanga.info'),
      FoxHere('FanFox', 'https://fanfox.net'),
      FoxHere('MangaHere', 'https://www.mangahere.cc'),
      MangaTown(),
      MangaKatana(),
      SelectorSite(
        'MangaPill',
        'https://mangapill.com',
        'en',
        listUrls: {'Latest': (p) => 'https://mangapill.com/chapters', 'Popular': (p) => 'https://mangapill.com/'},
        searchUrl: (q, p) => 'https://mangapill.com/search?q=${_q(q)}&page=$p',
        seriesLink: RegExp(r'^https://mangapill\.com/manga/\d+/[^/?#]+$'),
        rows: '#chapters a[href*="/chapters/"]',
        images: 'img.js-page',
        coverSel: 'img[data-src]',
        synopsisSel: 'p.text-sm',
        tagSel: 'a[href*="genre="]',
      ),
      SelectorSite(
        'TCB Scans',
        'https://tcbonepiecechapters.com',
        'en',
        listUrls: {'Series': (p) => 'https://tcbonepiecechapters.com/projects'},
        seriesLink: RegExp(r'^https://tcbonepiecechapters\.com/mangas/\d+/[^/?#]+$'),
        rows: 'main .mx-auto .grid .col-span-2 a',
        rowTitle: '.font-bold',
        rowName: '.text-gray-500',
        images: 'picture.fixed-ratio img',
        coverSel: 'main img',
      ),
      SelectorSite(
        'MangaBolt',
        'https://mangabolt.com',
        'en',
        listUrls: {'Latest': (p) => 'https://mangabolt.com/recent?page=$p', 'New': (p) => 'https://mangabolt.com/new-manga?page=$p'},
        searchUrl: (q, p) => 'https://mangabolt.com/search?q=${_q(q)}&page=$p',
        seriesLink: RegExp(r'^https://mangabolt\.com/series/[A-Za-z0-9]+/[^/?#]+$'),
        rows: '#chapter-entries li[data-chapter-entry] > a',
        rowTitle: '.chapter-row-copy span',
        images: 'img[alt*=" Page "]',
      ),
      SelectorSite(
        'Demonic Scans',
        'https://demonicscans.org',
        'en',
        listUrls: {'Latest': (p) => 'https://demonicscans.org/lastupdates.php?list=$p'},
        searchUrl: (q, p) => 'https://demonicscans.org/search.php?manga=${_q(q)}',
        seriesLink: RegExp(r'^https://demonicscans\.org/manga/[^/?#]+$'),
        rows: '#chapters-list li',
        rowLink: 'a',
        images: 'img.imgholder, .reader-page img',
      ),
      SelectorSite(
        'Dynasty Scans',
        'https://dynasty-scans.com',
        'en',
        listUrls: {'Series': (p) => 'https://dynasty-scans.com/series?page=$p'},
        searchUrl: (q, p) => 'https://dynasty-scans.com/search?q=${_q(q)}&classes%5B%5D=Series&page=$p',
        seriesLink: RegExp(r'^https://dynasty-scans\.com/series/[^/?#]+$'),
        cardScope: '#main',
        rows: 'dl.chapter-list dd a.name',
        images: '#reader img',
        scriptFirst: true,
        titleSel: '.tag-title b',
        coverSel: '.thumbnail',
        tagSel: '.tag-tags a',
      ),
      SelectorSite(
        'ZonaTMO',
        'https://zonatmo.org',
        'es',
        listUrls: {'Latest': (p) => 'https://zonatmo.org/biblioteca?order_item=creation&order_dir=desc&page=$p', 'Popular': (p) => 'https://zonatmo.org/biblioteca?order_item=likes_count&order_dir=desc&page=$p'},
        searchUrl: (q, p) => 'https://zonatmo.org/biblioteca?title=${_q(q)}&page=$p',
        seriesLink: RegExp(r'^https://zonatmo\.org/library/[^/]+/\d+/[^/?#]+$'),
        rows: 'li.upload-link',
        rowLink: '.chapter-detail a.btn-primary',
        rowTitle: '.chapter-number, h4',
        images: 'img.reader-image, #main-container img.viewer-image',
        titleSel: 'h1.element-title',
        coverSel: '.book-thumbnail',
        synopsisSel: 'p.element-description',
        tagSel: 'a.badge[href*="genders"]',
      ),
      SelectorSite(
        'LelscanFR',
        'https://www.lelscanfr.com',
        'fr',
        listUrls: {'Latest': (p) => 'https://www.lelscanfr.com/manga?page=$p'},
        searchUrl: (q, p) => 'https://www.lelscanfr.com/manga?title=${_q(q)}&page=$p',
        seriesLink: RegExp(r'^https://www\.lelscanfr\.com/manga/[^/?#]+$'),
        rows: '#chapters-list a[href*="/manga/"]',
        rowTitle: 'div.flex.gap-2 span',
        images: '#chapter-container img.chapter-image',
        titleSel: 'h2.text-2xl',
        pagedRows: true,
      ),
      Webtoons('en', 'en'),
      Guya('Guya', 'https://guya.cubari.moe'),
      Guya('Danke fürs Lesen', 'https://danke.moe'),
      Guya('Hachirumi', 'https://hachirumi.com', nsfw: true),
      FoOlSlide('LoliVault', 'https://lector.lolivault.net', 'es', nsfw: true),
      FoOlSlide('Seinagi', 'https://online.seinagi.org.es', 'es'),
      FoOlSlide('Seinagi Adulto', 'https://adulto.seinagi.org.es', 'es', nsfw: true),
      FoOlSlide('Seinagi Reader', 'https://reader.seinagi.org.es', 'es'),
      FoOlSlide('Manga Tellers', 'https://reader.mangatellers.gr', 'el'),
      FoOlSlide('Yagami', 'https://read.yagami.me', 'it'),
      SelectorSite(
        'MangaWorld',
        'https://www.mangaworld.me',
        'it',
        listUrls: {'Latest': (p) => 'https://www.mangaworld.me/archive?sort=newest&page=$p', 'Popular': (p) => 'https://www.mangaworld.me/archive?sort=most_read&page=$p'},
        searchUrl: (q, p) => 'https://www.mangaworld.me/archive?keyword=${_q(q)}&page=$p',
        seriesLink: RegExp(r'^https://www\.mangaworld\.me/manga/\d+/[^/?#]+/?$'),
        rows: 'li.ch-row a.ch, .chapters-wrapper .chapter a.chap',
        rowTitle: 'span.ch-name, span',
        images: 'img.reader-page, #page img.page-image',
        titleSel: 'h1',
      ),
      SelectorSite(
        'Komiku',
        'https://komiku.org',
        'id',
        listUrls: {'Latest': (p) => 'https://api.komiku.org/manga/page/$p/?orderby=modified'},
        searchUrl: (q, p) => 'https://api.komiku.org/?post_type=manga&s=${_q(q)}',
        seriesLink: RegExp(r'^https://komiku\.org/manga/[^/?#]+/?$'),
        rows: '#Daftar_Chapter td.judulseries a',
        rowTitle: 'span[itemprop="name"], span',
        images: '#Baca_Komik img',
        titleSel: '#Judul h1 span[itemprop="name"], #Judul h1',
      ),
      MangaPlus(),
      MangaPlus(edition: 1, lang: 'es', label: 'Español'),
      GigaViewer('Shōnen Jump+', 'https://shonenjumpplus.com'),
      GigaViewer('Tonari no Young Jump', 'https://tonarinoyj.jp'),
      GigaViewer('Comic DAYS', 'https://comic-days.com'),
      GigaViewer('Kurage Bunch', 'https://kuragebunch.com'),
      GigaViewer('MagComi', 'https://magcomi.com'),
      GigaViewer('Comic Gardo', 'https://comic-gardo.com'),
      GigaViewer('Comic Zenon', 'https://comic-zenon.com'),
      GigaViewer('Web Action', 'https://comic-action.com'),
      GigaViewer('Comic Trail', 'https://comic-trail.com'),
      GigaViewer('Comic Earth Star', 'https://comic-earthstar.com'),
      GigaViewer('Comic Ogyaaa', 'https://comic-ogyaaa.com'),
      GigaViewer('Sunday Webry', 'https://www.sunday-webry.com'),
      GigaViewer('Comic Seasons', 'https://comic-seasons.com'),
      GigaViewer('Comic Border', 'https://comicborder.com'),
      GigaViewer('Comic Y-Ours', 'https://comic-y-ours.com'),
      GigaViewer('Our Feel', 'https://ourfeel.jp'),
      GigaViewer('Feel Web', 'https://feelweb.jp'),
      GigaViewer('Ichicomi', 'https://ichicomi.com'),
      GigaViewer('Manga Time Square', 'https://mangatime-square.com'),
      MangaDex('es-la', 'es', label: 'Español'),
      Webtoons('es', 'es', label: 'Español'),
      Webtoons('fr', 'fr', label: 'Français'),
      Webtoons('id', 'id', label: 'Indonesia'),
      Webtoons('th', 'th', label: 'ไทย'),
      Webtoons('de', 'de', label: 'Deutsch'),
      MangaDex('pt-br', 'pt-BR', label: 'Português'),
      MangaDex('fr', 'fr', label: 'Français'),
      MangaDex('id', 'id', label: 'Indonesia'),
      MangaDex('it', 'it', label: 'Italiano'),
      MangaDex('tr', 'tr', label: 'Türkçe'),
      MangaDex('ru', 'ru', label: 'Русский'),
      MangaDex('vi', 'vi', label: 'Tiếng Việt'),
      MangaDex('ar', 'ar', label: 'العربية'),
      MangaDex('de', 'de', label: 'Deutsch'),
      MangaDex('pl', 'pl', label: 'Polski'),
    ];

List<MangaSite> _blogSites() => [
      BloggerSite('Duo Scans', 'https://duoscanlators.blogspot.com', 'pt-BR'),
      BloggerSite('Pink Rosa Scan', 'https://scanpinkrosa.blogspot.com', 'pt-BR'),
      BloggerSite('Ler 999', 'https://ler999.blogspot.com', 'pt-BR'),
      BloggerSite('Heck Scans', 'https://heckscans.blogspot.com', 'pt-BR'),
      BloggerSite('Apenas Uma Fã', 'https://apenasuma-fa.blogspot.com', 'pt-BR'),
      BloggerSite('Galax Mangá', 'https://galaxscanlator.blogspot.com', 'pt-BR'),
      BloggerSite('Solo Scanlator', 'https://solooscan.blogspot.com', 'pt-BR'),
      BloggerSite('WolfScan', 'https://wolfscanbr.blogspot.com', 'pt-BR'),
      BloggerSite('Dark Room Fansub', 'https://lector-darkroomfansub.blogspot.com', 'es', nsfw: true),
      BloggerSite('Dat-Gar Scan', 'https://datgarscanlation.blogspot.com', 'es'),
      BloggerSite('Manga Ai-land', 'https://manga-ai-land.blogspot.com', 'ar'),
      BloggerSite('Loner Translations', 'https://loner-tl.blogspot.com', 'ar'),
      BloggerSite('Yokai', 'https://yokai-team.blogspot.com', 'ar'),
      BloggerSite('Ngamen Komik', 'https://ngamenkomik05.blogspot.com', 'id'),
      BloggerSite('Shiyura Sub', 'https://shiyurasub.blogspot.com', 'id'),
      BloggerSite('Mikrokosmos Fansub', 'https://mikrokosmosfb.blogspot.com', 'tr', nsfw: true),
      BloggerSite('SNSCOEUR', 'https://snscoeurturkey.blogspot.com', 'tr', nsfw: true),
      BloggerSite('Shadow Çeviri', 'https://shadowceviri.blogspot.com', 'tr'),
    ];

List<MangaSite> _oneSeriesSites() => [
      OneSeries('heavenly-delusion.com'),
      OneSeries('blackcloveronline.com'),
      OneSeries('chainsawmannmanga.com'),
      OneSeries('the-apothecary-diaries.com'),
      OneSeries('jujutsukaisenmanga.pro'),
      OneSeries('readberserk.com'),
      OneSeries('jojolandsmanga.com'),
      OneSeries('ww7.readopm.com'),
      OneSeries('chainsawman-chapter.online'),
      OneSeries('ww4.readsololeveling.org'),
      OneSeries('dandadanmangas.online'),
      OneSeries('imanevilgod.com'),
      OneSeries('www.csmmangafree.com'),
      OneSeries('akanebanashimanga.website'),
      OneSeries('dragonballsupermanga.com'),
      OneSeries('orvmanhwa.online'),
      OneSeries('onlinechainsawmanmanga.us'),
      OneSeries('www.gutsberserk.com'),
      OneSeries('kaijunochapter.com'),
      OneSeries('onepunchmannmanga.com'),
      OneSeries('readkagura.com'),
      OneSeries('readspyxfamilymanga.com'),
      OneSeries('spyxfamilymanga.com'),
      OneSeries('w14.maid-sama.com'),
      OneSeries('vinlandsaga.website'),
      OneSeries('w14.punchonemanga.com'),
      OneSeries('sakamotodays.com.lv'),
      OneSeries('www.sxfmanga.net'),
      OneSeries('w22.thebeginningaftertheendmanga.com'),
      OneSeries('w26.boruto-twobluevortex.com'),
      OneSeries('w27.onepunchman-manga.net'),
      OneSeries('w28.jujutsukaisen-online.com'),
      OneSeries('w28.read-tokyorevengers.com'),
      OneSeries('w2.dandadanmanga.net'),
      OneSeries('w6.dandadan.net'),
      OneSeries('www2.gachiakutas.com'),
      OneSeries('ww5.blmangafree.com'),
      OneSeries('omniscientreadersviewpointt.com'),
      OneSeries('w50.blue-lock-manga.com'),
      OneSeries('w9.kaijimanga.com'),
      OneSeries('ww1.the-blue-lock.com'),
      OneSeries('w53.omniscientreaderviewpoint.com'),
      OneSeries('w2.ruridragon.com'),
      OneSeries('w82.thetowerofgod.com'),
    ];

List<MangaSite> _themeSites() => [
  Madara('3asq', 'https://3asq.online', 'ar'),
  Madara('Arbxcomix', 'https://arbxcomix.com', 'ar', nsfw: true),
  Madara('ArHentai', 'https://arhentai.net', 'ar', nsfw: true),
  Madara('MangaXHentai', 'https://mangaxhentai.com', 'ar', nsfw: true),
  Themesia('Akaza Scans', 'https://akazascans.org', 'en'),
  Madara('AllPornComic', 'https://allporncomic.io', 'en', nsfw: true),
  Madara('APComics', 'https://apcomics.org', 'en', nsfw: true),
  Madara('Aqua Manga', 'https://aquamanga.io', 'en'),
  Themesia('Arena Scans', 'https://arenascan.com', 'en'),
  Themesia('Aster Scans', 'https://asterscans.com', 'en'),
  Themesia('Athrea Scans', 'https://athreascans.com', 'en'),
  Madara('Bun Manga', 'https://bunmanga.com', 'en'),
  Madara('Cucumber Manga', 'https://cucumbermanga.com', 'en'),
  Madara('Decadence Scans', 'https://reader.decadencescans.com', 'en'),
  Madara('Doujin District', 'https://doujindistrict.com', 'en', nsfw: true),
  Themesia('Eva Scans', 'https://evascans.net', 'en'),
  Madara('Gakamangas', 'https://gakamangas.com', 'en'),
  Madara('GD Scans', 'https://gdscans.com', 'en'),
  Themesia('Hentai20', 'https://hentai20.io', 'en', nsfw: true),
  Themesia('Hentaidesi', 'https://hentaidesi.com', 'en', nsfw: true),
  Madara('HentaiXComic', 'https://hentaixcomic.com', 'en', nsfw: true),
  Madara('HentaiXDickgirl', 'https://hentaixdickgirl.com', 'en', nsfw: true),
  Madara('HentaiXYuri', 'https://hentaixyuri.com', 'en', nsfw: true),
  Madara('Hunlight', 'https://hunlightcomics.com', 'en'),
  Madara('Kaliscan', 'https://kaliscan.org', 'en', nsfw: true),
  Madara('Ken Scans', 'https://kensscan.com', 'en'),
  Themesia('King of Shojo', 'https://kingofshojo.com', 'en'),
  Madara('KokoMangas', 'https://kokomangas.com', 'en'),
  Madara('KS Scans', 'https://ksgroupscans.com', 'en'),
  Themesia('Lagoon Scans', 'https://lagoonscans.com', 'en'),
  Madara('LHTranslation', 'https://lhtranslation.net', 'en'),
  Madara('Lily Manga', 'https://lilymanga.net', 'en', nsfw: true),
  Madara('Lovesjane Scans', 'https://lovesjane.site', 'en'),
  Themesia('Madara Scans', 'https://madarascans.net', 'en'),
  Madara('Manga District', 'https://mangadistrict.com', 'en', nsfw: true),
  Madara('Manga Eclipse', 'https://mangaeclipse.com', 'en'),
  Themesia('Manga Trend', 'https://mangatrend.org', 'en'),
  Madara('Manga1', 'https://hentai1.io', 'en', nsfw: true),
  Madara('MangaCrazy', 'https://mangacrazy.net', 'en', nsfw: true),
  Madara('MangaForFree', 'https://mangaforfree.com', 'en'),
  Madara('MangaForFree.net', 'https://mangaforfree.net', 'en', nsfw: true),
  Madara('MangaFree', 'https://mangafree.info', 'en'),
  Madara('Mangamaniacs', 'https://mangamaniacs.org', 'en', nsfw: true),
  Madara('Mangapark.tv', 'https://mangapark.tv', 'en'),
  Madara('MangaRead', 'https://www.mangaread.org', 'en'),
  Madara('MangaReadz', 'https://www.mangareadz.com', 'en'),
  Madara('Mangasushi', 'https://mangasushi.org', 'en'),
  Madara('ManhuaHot', 'https://manhuahot.com', 'en'),
  Madara('ManhuaNext', 'https://manhuanext.com', 'en'),
  Madara('ManhuaPlus', 'https://manhuaplus.com', 'en'),
  Madara('Manhwa Club', 'https://manhwaclub.net', 'en'),
  Madara('ManhwaDen', 'https://www.manhwaden.com', 'en'),
  Madara('ManhwaHub', 'https://manhwahub.to', 'en', nsfw: true),
  Madara('ManhwaNex', 'https://manhwanex.com', 'en'),
  Madara('ManhwaReads', 'https://manhwareads.com', 'en'),
  Themesia('Nyrax Manga', 'https://nyraxmanga.com', 'en', nsfw: true),
  Madara('Octopus Manga', 'https://octopusmanga.com', 'en'),
  Madara('Orchisasia', 'https://www.orchisasia.org', 'en', nsfw: true),
  Madara('Paritehaber', 'https://www.paritehaber.com', 'en', nsfw: true),
  Madara('Petrotech Society', 'https://www.petrotechsociety.org', 'en', nsfw: true),
  Madara('Pornhwaz', 'https://www.pornhwaz.com', 'en', nsfw: true),
  Themesia('Rackus Comics', 'https://rackusreads.com', 'en'),
  Themesia('Rokari Comics', 'https://rokaricomics.com', 'en'),
  Madara('Ruby Comics', 'https://rubycomics.net', 'en'),
  Madara('S2Read', 'https://s2read.com', 'en'),
  Themesia('Scythe Scans', 'https://scythescans.com', 'en'),
  Madara('Seraphic Deviltry', 'https://seraphic-deviltry.com', 'en'),
  Themesia('Spring Toons', 'https://springtoons.com', 'en', nsfw: true),
  Themesia('Thunderscans', 'https://en-thunderscans.com', 'en'),
  Madara('Toonizy', 'https://toonizy.com', 'en'),
  Madara('Tritinia Scans', 'https://tritinia.org', 'en'),
  Madara('Yaksha Comics', 'https://yakshacomics.com', 'en'),
  Madara('Apoll Comics', 'https://apollcomics.es', 'es'),
  Themesia('Asian Lotus', 'https://asialotuss.com', 'es'),
  Themesia('Bymichi Scan', 'https://bymichiby.com', 'es'),
  Themesia('Cerberus Series', 'https://legionscans.com', 'es'),
  Madara('Grabber Zone', 'https://grabber.zone', 'es'),
  Madara('Hades Scans', 'https://lectorhades.latamtoon.com', 'es'),
  Madara('Iku Hentai', 'https://ikuhentai.net', 'es', nsfw: true),
  Madara('Inventario Oculto', 'https://inventariooculto.com', 'es'),
  Madara('Marmota Comics', 'https://marmota.me', 'es'),
  Madara('Monopoly Scan', 'https://monopolymanhua.com', 'es'),
  Madara('Mundo Manhwa', 'https://mundomanhwa.com', 'es'),
  Madara('Ragnarok Scanlation', 'https://ragnarokscanlation.org', 'es'),
  Themesia('Rakuen Translations', 'https://rakuentranslations.com', 'es'),
  Madara('Samurai Scan', 'https://samurai.j5z.xyz', 'es'),
  Madara('Seraphic Deviltry (Español)', 'https://spanish.seraphic-deviltry.com', 'es', nsfw: true),
  Madara('TopComicPorno', 'https://topcomicporno.com', 'es', nsfw: true),
  Themesia('TuManga', 'https://tumanga.net', 'es'),
  Themesia('Uchuujin Mangas', 'https://uchuujinmangas.com', 'es'),
  Themesia('UnderTranslations', 'https://undertranslations.com', 'es'),
  Madara('Yuri Online', 'https://yuri-online.com', 'es', nsfw: true),
  Madara('Hentai-Scantrad', 'https://hentai-scantrad.org', 'fr', nsfw: true),
  Madara('MangaShelf', 'https://mangashelf.co.il', 'he'),
  Themesia('Dojing', 'https://dojing.net', 'id', nsfw: true),
  Themesia('Kanzenin', 'https://kanzenin.info', 'id', nsfw: true),
  Themesia('Izanami Scans', 'https://izanamiscans.my.id', 'id'),
  Themesia('Kombatch', 'https://kombatch.cc', 'id'),
  Themesia('Komikindo', 'https://komikindo.click', 'id', nsfw: true),
  Themesia('Komikmu', 'https://komikmu.top', 'id'),
  Themesia('KomikStation', 'https://komikstation.org', 'id'),
  Themesia('Komiktap', 'https://komiktap.info', 'id', nsfw: true),
  Themesia('Kumapoi', 'https://kumapoi.info', 'id', nsfw: true),
  Themesia('Lian Scans', 'https://www.lianscans.com', 'id', nsfw: true),
  Themesia('Mangasusu', 'https://mangasusuku.com', 'id', nsfw: true),
  Themesia('Manhwadesu', 'https://manhwadesu.rest', 'id', nsfw: true),
  Themesia('Manhwalist', 'https://m1.manhwalist.my.id', 'id'),
  Themesia('Mihentai', 'https://mihentai.net', 'id', nsfw: true),
  Themesia('Ngomik', 'https://02.ngomik.cc', 'id'),
  Themesia('Noromax', 'https://noromax02.my.id', 'id'),
  Themesia('Rosyscans', 'https://rosyscans.com', 'id'),
  Themesia('Sasangeyou', 'https://sasangeyou.net', 'id'),
  Themesia('Sektedoujin', 'https://sektedoujin.cc', 'id', nsfw: true),
  Madara('AnimeShinigami', 'https://www.animeshinigami.com', 'it'),
  Madara('Beyond The Ataraxia', 'https://www.beyondtheataraxia.com', 'it'),
  Madara('ShinobiScans', 'https://shinobiscans.com', 'it'),
  Madara('Kmansin', 'https://kmansin09.top', 'ja'),
  Madara('Boruto Explorer', 'https://leitor.borutoexplorer.com.br', 'pt-BR'),
  Madara('Café com Yaoi', 'https://cafecomyaoi.com.br', 'pt-BR', nsfw: true),
  Madara('Euphoria Scan', 'https://euphoriascan.com', 'pt-BR'),
  Madara('Hanami Heaven', 'https://hanamiheaven.org', 'pt-BR', nsfw: true),
  Madara('Hentai Teca', 'https://hentaiteca.online', 'pt-BR', nsfw: true),
  Madara('Hot Cabaret Scan', 'https://hotcabaretscan.com', 'pt-BR'),
  Madara('Kami Sama Explorer', 'https://leitor.kamisama.com.br', 'pt-BR'),
  Madara('Manga Livre', 'https://mangalivre.to', 'pt-BR'),
  Madara('Monte Tai Scanlator', 'https://montetaiscanlator.xyz', 'pt-BR'),
  Madara('Nebulosa Scan', 'https://nebulosascan.com', 'pt-BR'),
  Madara('Ninja Scan', 'https://ninjacomics.xyz', 'pt-BR'),
  Madara('Nocturne Fansub', 'https://nocfsb.com', 'pt-BR', nsfw: true),
  Madara('Tankou Hentai', 'https://tankouhentai.com', 'pt-BR', nsfw: true),
  Themesia('Tsundoku', 'https://tsundoku.com.br', 'pt-BR'),
  Madara('Yuri on Air', 'https://yurionair.top', 'pt-BR', nsfw: true),
  Themesia('108Read', 'https://www.108read.com', 'th'),
  Madara('Cat300', 'https://cat-300.com', 'th'),
  Madara('Doodmanga', 'https://www.doodmanga.com', 'th'),
  Themesia('Doujin69', 'https://doujin69.com', 'th', nsfw: true),
  Themesia('Doujinmoon', 'https://doujinmoon.com', 'th', nsfw: true),
  Themesia('Ecchi-Doujin', 'https://ecchi-doujin.com', 'th', nsfw: true),
  Themesia('Flash-Manga', 'https://www.flash-manga.net', 'th'),
  Themesia('Go-Manga', 'https://www.go-mangax.com', 'th', nsfw: true),
  Themesia('God-Doujin', 'https://god-doujin.com', 'th', nsfw: true),
  Themesia('GodhMan', 'https://www.godhman.net', 'th'),
  Themesia('Inu Manga', 'https://www.inu-manga.net', 'th'),
  Themesia('Lami-Manga', 'https://mangalami.com', 'th'),
  Madara('Manga-Lc', 'https://manga-lc.net', 'th'),
  Madara('MangaIsekaiThai', 'https://www.mangaisekaithai.net', 'th'),
  Themesia('MangaKimi', 'https://www.mangakimi.com', 'th'),
  Themesia('MangaStep', 'https://mangastep.com', 'th'),
  Madara('ManhuaBug', 'https://www.manhuabug.com', 'th'),
  Madara('ManhuaThai', 'https://www.manhuathai.com', 'th'),
  Madara('ManhwaBreakup', 'https://www.manhwabreakup.com', 'th'),
  Themesia('NTR-Manga', 'https://www.ntr-manga.net', 'th', nsfw: true),
  Themesia('Reapertrans', 'https://reapertrans.com', 'th'),
  Themesia('Slow-Manga', 'https://www.slowmanga.net', 'th'),
  Themesia('Sodsaime', 'https://www.xn--l3c0azab5a2gta.com', 'th'),
  Themesia('Tanuki-Manga', 'https://www.tanuki-manga.net', 'th'),
  Themesia('ThaiManga', 'https://www.thaimanga.net', 'th'),
  Themesia('ToomTam-Manga', 'https://toomtam-manga.com', 'th'),
  Themesia('Toonhunter', 'https://toonhunter.com', 'th', nsfw: true),
  Themesia('Amanga Planet', 'https://www.amangaplanet.com.tr', 'tr'),
  Madara('Anikiga', 'https://anikiga.com', 'tr'),
  Madara('GhosToon', 'https://ghostoon.com', 'tr', nsfw: true),
  Madara('MangaWOW', 'https://mangawow.org', 'tr'),
  Madara('Minda Fansub', 'https://mindafansub.nl', 'tr', nsfw: true),
  Themesia('Nabicix', 'https://www.nabicix.com', 'tr'),
  Madara('Nona Fansub', 'https://nonafansub.com', 'tr', nsfw: true),
  Madara('Rüya Manga', 'https://www.ruyamanga2.com', 'tr'),
  Themesia('Serein Scan', 'https://sereinscan.com', 'tr'),
  Themesia('Shijie Scans', 'https://shijiescans.com', 'tr'),
  Madara('Tarot Scans', 'https://www.tarotscans.com', 'tr'),
  Madara('Tortuga Çeviri', 'https://tortugaceviri.com', 'tr'),
  Madara('TR Manga Oku', 'https://trmangaoku.com', 'tr'),
  Madara('Türkçe Manga', 'https://turkcemanga.com', 'tr'),
  Madara('Webtoonia', 'https://webtoonia.fun', 'tr', nsfw: true),
  Madara('Mehentai', 'https://mehentai.live', 'vi', nsfw: true),
  Madara('Nhà Đường', 'https://nhaduong.com', 'vi'),
  Madara('Rùa Hấp Chanh Dây', 'https://ruahapchanhday2.com', 'vi'),
    ];

abstract final class MangaSites {
  static final List<MangaSite> all = [..._ownSites(), ..._themeSites(), ..._blogSites(), ..._oneSeriesSites()];

  static List<MangaSite> get active => AppSettings.userSourcesOnly.value ? const [] : all;

  static final Map<String, MangaSite> _byId = {for (final s in all) s.id: s};

  static MangaSite? byId(String id) => _byId[id];

  static bool isSite(String id) => id.startsWith('ms:');

  static ({MangaSite site, String own})? resolve(String id) {
    if (!isSite(id)) return null;
    final rest = id.substring(3);
    final at = rest.indexOf(':');
    if (at < 0) return null;
    final site = _byId[rest.substring(0, at)];
    return site == null ? null : (site: site, own: rest.substring(at + 1));
  }

  static List<String> get languages {
    final n = <String, int>{};
    for (final s in all) {
      n[s.lang] = (n[s.lang] ?? 0) + 1;
    }
    return (n.keys.toList()..sort((a, b) => n[b]! - n[a]!));
  }


  static final _pictures = <String, MangaSite>{};

  static void notePicture(String url, MangaSite site) {
    if (url.isEmpty) return;
    _pictures.remove(url);
    _pictures[url] = site;
    if (_pictures.length > 6000) _pictures.remove(_pictures.keys.first);
  }

  static void noteSeries(Manga m) {
    final c = m.coverNormal ?? m.coverSmall;
    if (c == null || _pictures.containsKey(c) || !isSite(m.id)) return;
    final site = resolve(m.id)?.site;
    if (site != null) notePicture(c, site);
  }

  static Map<String, String>? headersFor(String url) => SitePictures.headersFor(url) ?? _pictures[url]?.imageHeaders;


  static const _pinKey = 'manga.sites.pinned', _adultKey = 'manga.sites.adult';

  static final pinned = ValueNotifier<List<String>>(const ['mangadex.org', 'mangapark.cc', 'asurascans.com']);

  static final adult = ValueNotifier<bool>(false);

  static final Listenable changes = Listenable.merge([pinned, adult]);

  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async {
    await load();
    return {
      'prefs': {'pinned': List<String>.from(pinned.value), 'adult': adult.value},
    };
  }

  static Future<void> syncApply(String k, Map<String, dynamic>? data) async {
    if (k != 'prefs' || data == null) return;
    _loaded = true;
    final prefs = await SharedPreferences.getInstance();
    final rawPinned = data['pinned'];
    if (rawPinned is List) {
      final list = [for (final id in rawPinned) if (_byId.containsKey('$id')) '$id'];
      pinned.value = list;
      await prefs.setStringList(_pinKey, list);
    }
    if (data['adult'] is bool) {
      final on = data['adult'] as bool;
      adult.value = on;
      await prefs.setBool(_adultKey, on);
    }
  }

  static bool _loaded = false;

  static Future<void> reload() async {
    _loaded = false;
    pinned.value = const ['mangadex.org', 'mangapark.cc', 'asurascans.com'];
    adult.value = false;
    await load();
  }

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final p = await SharedPreferences.getInstance();
    final saved = p.getStringList(_pinKey);
    if (saved != null) pinned.value = [for (final id in saved) if (_byId.containsKey(id)) id];
    adult.value = p.getBool(_adultKey) ?? false;
  }

  static Future<void> togglePin(MangaSite s) async {
    final l = [...pinned.value];
    if (!l.remove(s.id)) l.add(s.id);
    pinned.value = l;
    await (await SharedPreferences.getInstance()).setStringList(_pinKey, l);
  }

  static Future<void> setAdult(bool on) async {
    adult.value = on;
    await (await SharedPreferences.getInstance()).setBool(_adultKey, on);
  }

  @visibleForTesting
  static void debugReset() {
    _loaded = false;
    _pictures.clear();
  }
}
