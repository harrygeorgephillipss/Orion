# EPISTO server — for hosts that run containers (Railway, Fly.io, Koyeb, a VPS).
# Render can run the server without this file; see render.yaml.
FROM node:22-alpine

WORKDIR /app
COPY package.json ./
COPY src ./src

# The database and uploaded media live here. Mount a persistent volume at
# /data, or everything is lost when the container restarts.
ENV EPISTO_DB_PATH=/data/episto.db \
    EPISTO_MEDIA_DIR=/data/media \
    PORT=8080
RUN mkdir -p /data && chown node:node /data
VOLUME ["/data"]

USER node
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s \
  CMD wget -qO- http://127.0.0.1:8080/healthz || exit 1
CMD ["node", "--disable-warning=ExperimentalWarning", "src/index.js"]
