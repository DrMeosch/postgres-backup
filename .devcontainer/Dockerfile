FROM python:3.14-slim

RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive ACCEPT_EULA=Y apt-get install -y --no-install-recommends \
        curl \
    && rm -rf /var/lib/apt/lists/*

RUN groupadd -g 1000 web
RUN mkdir -p /home/web || exit 0
RUN useradd -u 1000 -g 1000 web -s /bin/sh -d /home/web
RUN chown -R web:web /home/web

USER web
RUN curl -fsSL https://chatgpt.com/codex/install.sh | CODEX_INSTALLER_USE_RELEASES_OPENAI_COM=no sh

COPY . /app

WORKDIR /app

EXPOSE 8000
