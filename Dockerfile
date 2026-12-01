# Fully qualified: podman (and other daemons without unqualified-search
# registries) refuse the short name "nginx:1.30-alpine".
FROM docker.io/library/nginx:1.30-alpine

# busybox in the base image already provides crond, wget, and flock.
# We only need git for clone/pull and tini to reap crond's children
# (nginx runs as PID 1 via exec and doesn't itself reap).
RUN apk add --no-cache git tini \
    && rm -rf /var/cache/apk/*

WORKDIR /srv

COPY nginx.conf       /etc/nginx/nginx.conf
COPY entrypoint.sh    /usr/local/bin/entrypoint.sh
COPY update.sh        /usr/local/bin/update.sh
COPY crontab          /etc/crontabs/root

# Strip Windows line endings: a checkout with CRLF (Git for Windows with
# core.autocrlf, or a ZIP download) breaks the scripts' shebang ("exec
# /usr/local/bin/entrypoint.sh failed: No such file or directory") and the
# crontab. .gitattributes keeps them LF in new clones; this covers the rest.
RUN sed -i 's/\r$//' /usr/local/bin/entrypoint.sh /usr/local/bin/update.sh /etc/crontabs/root \
    && chmod +x /usr/local/bin/entrypoint.sh /usr/local/bin/update.sh

ENV REPO_URL=https://github.com/kemalsanli/umtx2.git \
    REPO_REF=main \
    REPO_DIR=/srv/umtx2 \
    DOC_ROOT_SUBPATH=document/en/ps5

EXPOSE 80

ENTRYPOINT ["/sbin/tini", "--", "/usr/local/bin/entrypoint.sh"]
