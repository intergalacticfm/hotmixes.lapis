-- Logs what the OIDC gate sent back. Used as
--   header_filter_by_lua_block { (package.loaded["oidc-respond"] or require("oidc-respond"))() }
-- Returns a function so that calling it on every response is safe.
return function()
  local h = ngx.header
  local names = {}
  local sc = h["Set-Cookie"]
  if type(sc) == "table" then
    for _, v in ipairs(sc) do names[#names + 1] = tostring(v):match("^([^=]+)") end
  elseif type(sc) == "string" then
    names[1] = sc:match("^([^=]+)")
  end
  local loc = h["Location"]
  if type(loc) == "table" then loc = loc[1] end
  if loc then loc = tostring(loc):gsub("%?.*$", "") end
  ngx.log(ngx.NOTICE, "oidc response status=", ngx.status,
    " set_cookie=", (#names > 0 and table.concat(names, ",") or "none"),
    " location=", tostring(loc or "-"))
end
