FROM node:bookworm-slim@sha256:4a5807762790d6e489c993634938788d597859e636be4c5219f4f3690119ba2f

RUN mkdir -p /app || exit 0
RUN mkdir -p /home/node/.local/npm/bin || exit 0
RUN chown -R node:node /app /home/node


ENV PATH="/home/node/.local/npm/bin:${PATH}"
ENV NPM_CONFIG_PREFIX=/home/node/.local/npm

USER node
RUN npm install -g @openai/codex

WORKDIR /app
