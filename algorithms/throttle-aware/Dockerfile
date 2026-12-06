ARG NGINX_VERSION=1.30.7

# --- Stage 1: Build NGINX with custom throttle-aware module ---
FROM debian:bookworm-slim AS builder
ARG NGINX_VERSION

RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    ca-certificates \
    curl \
    libpcre2-dev \
    zlib1g-dev \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /usr/src
RUN curl -fsSL "https://nginx.org/download/nginx-${NGINX_VERSION}.tar.gz" -o nginx.tar.gz \
    && tar -xzf nginx.tar.gz \
    && rm nginx.tar.gz

COPY . /usr/src/throttle-aware
RUN find /usr/src/throttle-aware -type f \( -name '*.c' -o -name '*.h' -o -name 'config' -o -name '*.json' \) \
    -exec sed -i 's/\r$//' {} +

WORKDIR /usr/src/nginx-${NGINX_VERSION}
RUN ./configure \
    --prefix=/etc/nginx \
    --sbin-path=/usr/sbin/nginx \
    --conf-path=/etc/nginx/nginx.conf \
    --error-log-path=/var/log/nginx/error.log \
    --http-log-path=/var/log/nginx/access.log \
    --pid-path=/run/nginx.pid \
    --lock-path=/run/nginx.lock \
    --with-pcre-jit \
    --with-http_stub_status_module \
    --with-ld-opt="-lm" \
    --add-module=/usr/src/throttle-aware \
    && make -j"$(nproc)" \
    && make install

# --- Stage 2: Lean runtime image ---
FROM debian:bookworm-slim

RUN apt-get update && apt-get install -y --no-install-recommends \
    libpcre2-8-0 \
    zlib1g \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /var/log/nginx /var/cache/nginx /etc/nginx/conf.d /run

COPY --from=builder /usr/sbin/nginx /usr/sbin/nginx
COPY --from=builder /etc/nginx /etc/nginx

ENV LB_CONFIG_PATH=/etc/nginx/lb_config.json

EXPOSE 80
CMD ["nginx", "-g", "daemon off;"]