# Production image for the game server. compose.yaml builds it on the VPS.
# For local development, use `npm start` instead (see README.md).
FROM node:26-alpine

ENV NODE_ENV=production
WORKDIR /app
ENV EVENT_LOG_PATH=/app/data/playtest.jsonl \
    GHOST_CONFIG_PATH=/app/data/ghost-config.json

# Dependencies first, so Docker reuses this layer while package-lock.json is
# unchanged.
COPY package.json package-lock.json ./
COPY server/package.json ./server/
COPY loadtest/package.json ./loadtest/
COPY shared/package.json ./shared/
COPY admin-dashboard/package.json ./admin-dashboard/
RUN npm ci --omit=dev --workspace=server

WORKDIR /app/server
COPY server/src ./src
RUN mkdir /app/data && chown node:node /app/data

# The commit this image was built from, so `docker inspect` shows what is live.
# It comes last because a new value invalidates the cache of later steps.
ARG GIT_SHA=unknown
ENV GIT_SHA=$GIT_SHA
LABEL org.opencontainers.image.revision=$GIT_SHA

# The image's unprivileged user, not root.
USER node
CMD ["node", "src/index.js"]
