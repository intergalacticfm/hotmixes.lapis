-- OIDC gate for the Lapis app.
-- Auth is on when OIDC_DISCOVERY is set; otherwise every request passes through.
local env = os.getenv

local function setting(name)
  local v = env(name)
  if v == nil or v == "" then return nil end
  return v
end

local function scheme()
  local h = ngx.req.get_headers()
  local proto = h["x-forwarded-proto"]
  if proto then return (proto:gsub(",.*", ""):gsub("%s", "")) end
  return ngx.var.scheme
end

return function()
  local discovery = setting("OIDC_DISCOVERY")
  if not discovery then return end   -- auth disabled (local development)

  local redirect_uri = setting("OIDC_REDIRECT_URI")
    or (scheme() .. "://" .. ngx.var.http_host .. "/redirect_uri")

  local opts = {
    discovery = discovery,
    client_id = setting("OIDC_CLIENT_ID"),
    client_secret = setting("OIDC_CLIENT_SECRET"),
    redirect_uri = redirect_uri,
    scope = setting("OIDC_SCOPE") or "openid email profile",
    session_config = {
      secret = setting("OIDC_SESSION_SECRET"),
      cookie = { name = "hotmixes_session" },
    },
  }

  local res, err = require("resty.openidc").authenticate(opts)
  if err then
    ngx.log(ngx.ERR, "openidc: ", tostring(err))
    ngx.status = ngx.HTTP_UNAUTHORIZED
    ngx.header["Content-Type"] = "text/plain"
    ngx.print("Unauthorized")
    return ngx.exit(ngx.HTTP_UNAUTHORIZED)
  end

  ngx.req.set_header("X-User", res.id_token.sub or "")
  ngx.req.set_header("X-User-Email", res.id_token.email or "")
end
