# syntax=docker/dockerfile:1

# Exact versions resolved from the `devEngines` ranges in package.json.
ARG NODE_VERSION
ARG PNPM_VERSION

# Use musl to avoid sharp memory leaks with the glibc allocator.
# @see https://sharp.pixelplumbing.com/install#linux-memory-allocator
FROM node:${NODE_VERSION:?required}-alpine AS build

ARG PNPM_VERSION

ENV PNPM_HOME=/home/node/.local/share/pnpm
ENV PATH="$PNPM_HOME/bin:$PATH"
RUN npm install --global "pnpm@${PNPM_VERSION:?required}"

RUN mkdir /app && chown -R node:node /app
WORKDIR /app

USER node

COPY --chown=node:node package.json pnpm-lock.yaml pnpm-workspace.yaml ./

ENV CI=true
# Node is already supplied by the base image; keep runtime management local to developers.
ENV PNPM_CONFIG_RUNTIME=false
RUN pnpm fetch
# Defer project preparation until the source files are available, while caching dependencies.
RUN pnpm install --frozen-lockfile --offline --ignore-scripts

# Includes the restored Astro assets cache when present (see .dockerignore).
COPY --chown=node:node --exclude=Caddyfile ./ ./

# Rebuild deferred dependencies and run the project's prepare hook with its sources available.
RUN pnpm rebuild --pending

ARG PUBLIC_APP_BASE_PATH
ARG PUBLIC_APP_BASE_URL
ARG PUBLIC_BOTS
ARG PUBLIC_GOOGLE_SITE_VERIFICATION
ARG PUBLIC_IMPRINT_SERVICE_BASE_URL
ARG PUBLIC_MATOMO_BASE_URL
ARG PUBLIC_MATOMO_ID
ARG PUBLIC_REDMINE_ID

# disable validation for runtime environment variables
ENV ENV_VALIDATION=public

ENV NODE_ENV=production

RUN pnpm run build

# Export the updated assets cache back to CI without including it in the runtime image.
FROM scratch AS astro-cache

COPY --from=build /app/node_modules/.astro/assets /assets
COPY --from=build /app/node_modules/.astro/fonts /fonts

# serve
FROM caddy:2-alpine AS serve

RUN addgroup -S -g 10001 caddy && adduser -S -D -H -u 10001 -G caddy caddy \
	&& chown -R caddy:caddy /config /data

WORKDIR /usr/share/caddy

ARG PUBLIC_APP_BASE_PATH
ENV APP_BASE_PATH=${PUBLIC_APP_BASE_PATH}

COPY Caddyfile /etc/caddy/Caddyfile

# The build prunes unreferenced originals while preserving linked images and downloads.
COPY --from=build /app/dist /usr/share/caddy

USER 10001:10001

RUN caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile

EXPOSE 3000

CMD ["caddy", "run", "--config", "/etc/caddy/Caddyfile"]
