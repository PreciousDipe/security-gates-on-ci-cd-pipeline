# syntax=docker/dockerfile:1

FROM alpine:3.24.4 AS build
RUN apk add --no-cache nodejs~24 npm
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts \
 && npm cache clean --force

FROM alpine:3.24.4 AS runtime
ARG APP_VERSION=dev
LABEL org.opencontainers.image.title="order-service" \
      org.opencontainers.image.description="Order service (prices from product-service, stored in PostgreSQL)" \
      org.opencontainers.image.licenses="MIT"

RUN apk add --no-cache nodejs~24 \
 && apk upgrade --no-cache \
 && addgroup -S -g 1001 app \
 && adduser -S -u 1001 -G app -H -h /app -s /sbin/nologin app

WORKDIR /app
ENV NODE_ENV=production \
    NODE_OPTIONS="--max-old-space-size=192" \
    PORT=3000 \
    APP_VERSION=${APP_VERSION}

COPY --from=build /app/node_modules ./node_modules
COPY package.json ./
COPY src ./src

USER 1001:1001
EXPOSE 3000
HEALTHCHECK --interval=15s --timeout=5s --start-period=10s --retries=3 \
  CMD ["node", "src/healthcheck.js"]
STOPSIGNAL SIGTERM
CMD ["node", "src/server.js"]
