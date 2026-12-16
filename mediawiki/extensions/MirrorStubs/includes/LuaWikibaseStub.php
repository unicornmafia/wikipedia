<?php

namespace MediaWiki\Extension\MirrorStubs;

use MediaWiki\Extension\Scribunto\Engines\LuaCommon\LibraryBase;

/** mw.wikibase with no data behind it: every page is "not connected to Wikidata". */
class LuaWikibaseStub extends LibraryBase {
	public function register() {
		return $this->getEngine()->registerInterface( __DIR__ . '/mw.wikibase.lua', [], [] );
	}
}
