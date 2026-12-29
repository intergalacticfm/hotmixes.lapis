FROM openresty/openresty:1.29.2.5-1-alpine-fat

ENV LAPIS_VERSION=1.16.0

RUN apk add openssl-dev git
RUN apk --no-cache add findutils
RUN apk --no-cache add coreutils
RUN opm get spacewander/luafilesystem
RUN luarocks install luasec
RUN luarocks install busted
RUN luarocks install lapis ${LAPIS_VERSION}
RUN luarocks install moonscript
RUN luarocks install lua-resty-http
RUN luarocks install lua-resty-session
RUN luarocks install lua-resty-jwt
RUN luarocks install lua-resty-openidc

WORKDIR /srv/lapis

CMD lapis server $ENVIRONMENT
