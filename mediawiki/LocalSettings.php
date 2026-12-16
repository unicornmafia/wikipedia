<?php
# Wikipedia mirror (MediaWiki 1.47).
# LAN: http://10.10.0.10:8889   Public: https://wikipedia.marshbot.com (nginx on macross)
# Content is imported from the enwiki dumps; see ~/src/wiki/README.md.
if ( !defined( 'MEDIAWIKI' ) ) {
	exit;
}

$wgSitename = "Wikipedia (mirror)";
$wgMetaNamespace = "Wikipedia";          // ns 4, as on enwiki
// Derive the server from each request so both the LAN address and the public
// name work; X-Forwarded-Proto from the macross proxy makes it https there.
$wgServer = "https://wikipedia.marshbot.com";  // fixed: links baked into cached pages must not depend on who viewed first
$wgCanonicalServer = "https://wikipedia.marshbot.com";   // canonical links, feeds
$wgScriptPath = "";
$wgArticlePath = "/wiki/$1";
$wgResourceBasePath = $wgScriptPath;
$wgLanguageCode = "en";
$wgLocaltimezone = "UTC";
$wgLogos = [ '1x' => "https://upload.wikimedia.org/wikipedia/en/8/80/Wikipedia-logo-v2.svg" ];

## Database
$wgDBtype = "mysql";
$wgDBserver = "db";
$wgDBname = "wiki";
$wgDBuser = "wiki";
$wgDBpassword = trim( file_get_contents( '/run/secrets/wiki_db_password' ) );
$wgDBTableOptions = "ENGINE=InnoDB, DEFAULT CHARSET=binary";
$wgSecretKey = trim( file_get_contents( '/run/secrets/wiki_secret_key' ) );

## enwiki's extra namespaces (from the dump's <siteinfo>)
$wgExtraNamespaces = [
	100 => 'Portal', 101 => 'Portal_talk',
	118 => 'Draft', 119 => 'Draft_talk',
	126 => 'MOS', 127 => 'MOS_talk',
	710 => 'TimedText', 711 => 'TimedText_talk',
	1728 => 'Event', 1729 => 'Event_talk',
];
$wgNamespacesWithSubpages[NS_MAIN] = false;
$wgNamespacesWithSubpages[NS_TEMPLATE] = true;

## Caching. Parsing a big enwiki page can take seconds, so keep parser output for a long time.
$wgMainCacheType = CACHE_ACCEL;
$wgParserCacheType = CACHE_DB;           // objectcache table (on the NAS drive)
$wgParserCacheExpireTime = 86400 * 365;
$wgSessionCacheType = CACHE_DB;
$wgCacheDirectory = "/tmp/mw-cache";
$wgUseFileCache = false;
$wgJobRunRate = 0;                       // run jobs with runJobs.php if ever needed

## Images: none stored locally; use Wikimedia Commons over the internet.
$wgEnableUploads = false;
$wgUseInstantCommons = true;
$wgUseImageMagick = true;     // must be on, or Commons images are shown full-size (no scaler => no thumbs)

## Read-only to the public: only logged-in users can edit, no sign-ups.
$wgGroupPermissions['*']['edit'] = false;
$wgGroupPermissions['*']['createaccount'] = false;
$wgGroupPermissions['user']['edit'] = true;

## Search: no full-text index yet (needs CirrusSearch/Elasticsearch).
## Title "go" search still works; full-text searches go to the Kiwix mirror.
$wgDisableTextSearch = true;
$wgSearchForwardUrl = "http://10.10.0.10:8888/search?books.name=wikipedia_en_all_maxi_2026-08&pattern=$1";

## Skin
wfLoadSkin( 'Vector' );
wfLoadSkin( 'MonoBook' );
$wgDefaultSkin = "vector-2022";

## Extensions that enwiki's templates rely on
wfLoadExtensions( [
	'ParserFunctions', 'Scribunto', 'Cite', 'CiteThisPage', 'TemplateStyles',
	'TemplateData', 'ImageMap', 'InputBox', 'Poem', 'SyntaxHighlight_GeSHi',
	'Math', 'CategoryTree', 'TextExtracts', 'PageImages', 'WikiEditor', 'CodeEditor',
	'TitleBlacklist',   // for mw.ext.TitleBlacklist (no blacklist configured)
	'MirrorStubs',      // mediawiki/extensions: no-data mw.wikibase, no-op #coordinates
	// 'WikiHiero', // replaced by HieroFont (handles <hiero>); mounted from mediawiki/extensions
] );

## HieroFont: one web font per page with exactly its Unicode hieroglyphs
wfLoadExtension( 'HieroFont' );                   // mounted from ~/src/HieroFont
$wgHieroFontPython = '/opt/hierofont/bin/python'; // venv baked into the image
$wgDebugLogGroups['HieroFont'] = '/var/www/html/images/hierofont/debug.log';
$wgScribuntoDefaultEngine = 'luasandbox';
$wgScribuntoEngineConf['luasandbox']['cpuLimit'] = 10;   // same as enwiki
$wgScribuntoUseGeSHi = true;
$wgScribuntoUseCodeEditor = true;
$wgPFEnableStringFunctions = false;      // as on enwiki
$wgExpensiveParserFunctionLimit = 500;   // as on enwiki

## enwiki's MediaWiki: namespace pages (Common.css etc.) come with the import.
$wgUseSiteJs = true;
$wgUseSiteCss = true;
$wgAllowSiteCSSOnRestrictedPages = true;

$wgShowExceptionDetails = true;          // LAN-only; helpful while getting it working

## Re-render pages cached before <hiero> support and MirrorStubs were added
$wgCacheEpoch = "20261215013817";
