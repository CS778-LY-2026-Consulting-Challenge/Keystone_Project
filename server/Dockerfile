# Production image for the game server. compose.yaml builds it on the VPS.
# For local development, use `npm start` instead (see README.md).
FROM node:26-alpine

ENV NODE_ENV=production
WORKDIR /app

# Dependencies first, so Docker reuses this layer while package-lock.json is
# unchanged.
COPY package.json package-lock.json ./
RUN npm ci --omit=dev

COPY src ./src
RUN mkdir data && chown node:node data

# The commit this image was built from, so `docker inspect` shows what is live.
# It comes last because a new value invalidates the cache of later steps.
ARG GIT_SHA=unknown
ENV GIT_SHA=$GIT_SHA
LABEL org.opencontainers.image.revision=$GIT_SHA

# The image's unprivileged user, not root.
USER node
CMD ["node", "src/index.js"]
