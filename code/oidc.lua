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

local function log(level, event, detail)
  ngx.log(level, "oidc ", event, detail and (" " .. detail) or "")
end

return function()
  local discovery = setting("OIDC_DISCOVERY")
  if not discovery then
    log(ngx.NOTICE, "disabled", "no OIDC_DISCOVERY set")
    return
  end

  local redirect_uri = setting("OIDC_REDIRECT_URI")
    or (scheme() .. "://" .. ngx.var.http_host .. "/redirect_uri")

  local opts = {
    discovery = discovery,
    client_id = setting("OIDC_CLIENT_ID"),
    client_secret = setting("OIDC_CLIENT_SECRET"),
    redirect_uri = redirect_uri,
    scope = setting("OIDC_SCOPE") or "openid email profile",
    use_pkce = true,
    session_config = {
      secret = setting("OIDC_SESSION_SECRET"),
      cookie = { name = "hotmixes_session" },
    },
  }

  local path = ngx.var.uri
  local redirect_path = redirect_uri:match("^[a-z]+://[^/]+(/[^?#]*)") or "/"
  local is_callback = path == redirect_path or path == "/redirect_uri"
  local has_cookie = (ngx.var.cookie_hotmixes_session ~= nil and ngx.var.cookie_hotmixes_session ~= "")

  log(ngx.NOTICE, "check", "path=" .. path
    .. " host=" .. tostring(ngx.var.http_host)
    .. " scheme=" .. scheme()
    .. " cookie=" .. tostring(has_cookie)
    .. " callback=" .. tostring(is_callback)
    .. " has_code=" .. tostring(ngx.var.arg_code ~= nil)
    .. (ngx.var.arg_error and (" provider_error=" .. tostring(ngx.var.arg_error)
       .. " provider_error_description=" .. tostring(ngx.var.arg_error_description)) or ""))

  local res, err, target_url, session = require("resty.openidc").authenticate(opts)
  if err then
    log(ngx.ERR, "failed", "path=" .. path .. " err=" .. tostring(err))
    ngx.status = ngx.HTTP_UNAUTHORIZED
    ngx.header["Content-Type"] = "text/plain"
    ngx.print("Unauthorized")
    return ngx.exit(ngx.HTTP_UNAUTHORIZED)
  end

  if not res then
    -- authenticate did not return a token. Normally it has already sent a 302
    -- to the provider (ngx.redirect exits this request, so we rarely get here).
    log(ngx.NOTICE, "no token", "path=" .. path
      .. " status=" .. tostring(ngx.status)
      .. " redirect_uri=" .. redirect_uri)
    return
  end

  local user = res.id_token and res.id_token.sub or "?"
  local email = res.id_token and res.id_token.email or ""
  log(ngx.NOTICE, "authenticated", "path=" .. path .. " sub=" .. user
    .. " email=" .. email
    .. " via_callback=" .. tostring(is_callback)
    .. " redirect_uri=" .. redirect_uri)

  ngx.req.set_header("X-User", user)
  ngx.req.set_header("X-User-Email", email)
end
