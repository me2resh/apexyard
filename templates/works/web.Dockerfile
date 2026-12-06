# Reference Node web app. Adapt dependencies and build steps to the project.
# The registry supplies seed and start. Start must bind to 0.0.0.0.
FROM node:22-bookworm-slim
WORKDIR /app
COPY . .
RUN npm ci && npm run build && chown -R node:node /app
USER node
EXPOSE 3000
# The launcher overrides the entrypoint and runs registry seed, then start.
CMD ["npm", "run", "start:qa"]
