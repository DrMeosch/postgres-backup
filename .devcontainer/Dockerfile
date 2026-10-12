FROM node:bookworm-slim@sha256:86f07bc9c5dce4578cf37e5a418b7bfc7f817cda25cde66e2b66e95ed86c4567

RUN mkdir -p /app || exit 0
RUN mkdir -p /home/node/.local/npm/bin || exit 0
RUN chown -R node:node /app /home/node


ENV PATH="/home/node/.local/npm/bin:${PATH}"
ENV NPM_CONFIG_PREFIX=/home/node/.local/npm

USER node
RUN npm install -g @openai/codex

WORKDIR /app
