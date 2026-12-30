-- A member's pass from intergalactic.fm: ?pass=<ES256 token>, good 24 hours.
-- Checked against the public keys at IFM_KEYS_URL
-- (default https://intergalactic.fm/ifm-archive/keys.json).
local cjson = require "cjson.safe"
local http = require "resty.http"

local ISSUER = "https://intergalactic.fm"
local KEYS_URL = os.getenv("IFM_KEYS_URL")
if KEYS_URL == nil or KEYS_URL == "" then
  KEYS_URL = ISSUER .. "/ifm-archive/keys.json"
end

local function log(event, detail)
  ngx.log(ngx.NOTICE, "ifm ", event, detail and (" " .. detail) or "")
end

local function b64u(s)
  s = s:gsub("%-", "+"):gsub("_", "/")
  local rest = #s % 4
  if rest > 0 then s = s .. string.rep("=", 4 - rest) end
  return ngx.decode_base64(s)
end

local parsed = nil   -- this worker's parsed keys, by kid

local function parse(blob)
  local pkey = require "resty.openssl.pkey"
  local keys = {}
  for _, k in ipairs((blob and cjson.decode(blob) or {}).keys or {}) do
    if k.kty == "EC" and k.crv == "P-256" and k.kid then
      local p = pkey.new(cjson.encode(k), { format = "JWK" })
      if p then keys[k.kid] = p end
    end
  end
  return keys
end

-- The public key for this kid. The key file is cached in a shared dict for two
-- hours; an unknown kid makes us read it again, at most once a minute.
local function key_for(kid)
  local dict = ngx.shared.ifm_keys
  local blob = dict:get("blob")
  if blob and blob ~= (parsed and parsed.blob) then
    parsed = { blob = blob, keys = parse(blob) }
  end
  if parsed and parsed.keys[kid] then return parsed.keys[kid] end
  local tried = dict:get("tried")
  if tried and ngx.time() - tried < 60 then return nil end
  dict:set("tried", ngx.time(), 120)
  local httpc = http.new()
  httpc:set_timeout(3000)
  local res, err = httpc:request_uri(KEYS_URL, { ssl_verify = true })
  if not res or res.status ~= 200 then
    log("keys unreadable", "err=" .. tostring(err or (res and res.status)))
    return nil
  end
  dict:set("blob", res.body, 7200)
  parsed = { blob = res.body, keys = parse(res.body) }
  return parsed.keys[kid]
end

-- Returns the member number, or nil and a reason.
local function member(token)
  if type(token) ~= "string" or #token > 6000 then return nil, "bad token" end
  local h, b, s = token:match("^([^.]+)%.([^.]+)%.([^.]+)$")
  if not h then return nil, "not a three-part token" end
  local head = cjson.decode(b64u(h) or "")
  local body = cjson.decode(b64u(b) or "")
  if type(head) ~= "table" or type(body) ~= "table" then return nil, "unreadable" end
  if head.alg ~= "ES256" then return nil, "alg is not ES256" end
  local key = key_for(head.kid)
  if not key then return nil, "unknown key " .. tostring(head.kid) end
  local sig = b64u(s)
  if not sig or #sig ~= 64 then return nil, "bad signature length" end
  if not key:verify(sig, h .. "." .. b, "sha256", nil, { ecdsa_use_raw = true }) then
    return nil, "signature does not match"
  end
  local now = ngx.time()
  if body.iss ~= ISSUER or body.aud ~= "archive" then return nil, "wrong iss or aud" end
  if not (body.exp and body.exp > now and body.iat and body.iat < now + 300) then return nil, "expired" end
  local sub = tostring(body.sub or ""):gsub("[^%w%-_]", "")
  if sub == "" then return nil, "no sub" end
  return sub
end

local _M = {}

-- To be called from access_by_lua. Returns true when the request was let through
-- or refused (and has been answered), false when there is no pass and OIDC should run.
function _M.check()
  local pass = ngx.var.arg_pass
  if not pass then return false end

  -- /data/ is the archive files; *.json is the read-only content API
  -- that intergalactic.fm uses to discover them.
  local uri = ngx.var.uri
  local allowed = uri:find("^/data/") or uri:find("%.json$")
  if not allowed then
    log("refused", "pass on a path outside /data/ and *.json")
    ngx.status = ngx.HTTP_FORBIDDEN
    ngx.print("Forbidden")
    ngx.exit(ngx.HTTP_FORBIDDEN)
  end

  local who, why = member(pass)
  if not who then
    log("refused", "reason=" .. tostring(why))
    ngx.status = ngx.HTTP_FORBIDDEN
    ngx.print("Forbidden")
    ngx.exit(ngx.HTTP_FORBIDDEN)
  end

  -- keep the pass out of any log or header downstream
  local args = ngx.req.get_uri_args()
  args.pass = nil
  ngx.req.set_uri_args(args)

  log("allowed", "path=" .. ngx.var.uri .. " member=" .. who)
  for _, h in ipairs({ "X-User", "X-User-Name", "X-User-Email", "X-User-Groups", "X-Archive-Member" }) do
    ngx.req.clear_header(h)
  end
  ngx.req.set_header("X-User", who)
  ngx.req.set_header("X-Archive-Member", who)
  return true
end

return _M
