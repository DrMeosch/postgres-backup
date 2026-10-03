FROM node:bookworm-slim@sha256:662933cf47f013bc8e4beb31a6116448427a82057ba7c42c97e4c5ba766504c2

RUN mkdir -p /app || exit 0
RUN mkdir -p /home/node/.local/npm/bin || exit 0
RUN chown -R node:node /app /home/node


ENV PATH="/home/node/.local/npm/bin:${PATH}"
ENV NPM_CONFIG_PREFIX=/home/node/.local/npm

USER node
RUN npm install -g @openai/codex

WORKDIR /app
