-- Stand-in for Wikibase's mw.wikibase: answers as if no page had a Wikidata item,
-- so modules fall back to local parameters instead of throwing Lua errors.
local wikibase = {}

local function none() return nil end
local function empty() return {} end
local function blank() return '' end

wikibase.getEntity = none
wikibase.getEntityObject = none
wikibase.getEntityIdForCurrentPage = none
wikibase.getEntityIdForTitle = none
wikibase.getEntityUrl = none
wikibase.getLabel = none
wikibase.getLabelByLang = none
wikibase.getLabelWithLang = function () return nil, nil end
wikibase.getDescription = none
wikibase.getDescriptionByLang = none
wikibase.getDescriptionWithLang = function () return nil, nil end
wikibase.getSitelink = none
wikibase.getBadges = empty
wikibase.getBestStatements = empty
wikibase.getAllStatements = empty
wikibase.getReferencedEntityId = none
wikibase.resolvePropertyId = none
wikibase.getPropertyOrder = empty
wikibase.orderProperties = function ( props ) return props or {} end
wikibase.entityExists = function () return false end
wikibase.isValidEntityId = function ( id )
	return type( id ) == 'string' and ( id:match( '^[QPLM]%d+$' ) ~= nil
		or id:match( '^L%d+%-[FS]%d+$' ) ~= nil )
end
wikibase.getGlobalSiteId = function () return 'enwiki' end
wikibase.renderSnak = blank
wikibase.formatValue = blank
wikibase.renderSnaks = blank
wikibase.formatValues = blank

-- anything not listed above also answers "nothing"
setmetatable( wikibase, { __index = function () return none end } )

function wikibase.setupInterface()
	wikibase.setupInterface = nil
	mw_interface = nil
	mw = mw or {}
	mw.wikibase = wikibase
	package.loaded['mw.wikibase'] = wikibase
end

return wikibase
