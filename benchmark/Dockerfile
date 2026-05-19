FROM node:20-alpine

WORKDIR /app

COPY api/package*.json ./
RUN npm ci --omit=dev

COPY benchmark ./benchmark

CMD ["node", "benchmark/reserve-load-test.js"]