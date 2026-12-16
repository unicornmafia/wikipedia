<?php

namespace MediaWiki\Extension\MirrorStubs;

use MediaWiki\Extension\Scribunto\Hooks\ScribuntoExternalLibrariesHook;
use MediaWiki\Hook\ParserFirstCallInitHook;
use MediaWiki\Output\Hook\BeforePageDisplayHook;
use MediaWiki\Parser\Parser;

class Hooks implements BeforePageDisplayHook, ParserFirstCallInitHook, ScribuntoExternalLibrariesHook {

	/** Hide the "no Wikidata data" error messages templates print. */
	public function onBeforePageDisplay( $out, $skin ): void {
		$out->addModuleStyles( 'ext.mirrorStubs.hideErrors' );
	}

	/** {{#coordinates:...}} only stores data for GeoData's API on Wikipedia; it shows nothing. */
	public function onParserFirstCallInit( $parser ) {
		$parser->setFunctionHook( 'coordinates', static fn ( Parser $p ) => '' );
	}

	public function onScribuntoExternalLibraries( string $engine, array &$extraLibraries ) {
		if ( $engine === 'lua' ) {
			$extraLibraries['mw.wikibase'] = LuaWikibaseStub::class;
		}
	}
}
