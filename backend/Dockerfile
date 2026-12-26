FROM node:26-alpine
WORKDIR /srv/backend
COPY package.json package-lock.json ./
RUN npm ci --omit=dev
COPY src ./src
COPY migrations ./migrations
COPY scripts/provision.mts ./scripts/
RUN mkdir /data && chown node:node /data
USER node
EXPOSE 8787
CMD ["node", "src/server.mts"]
