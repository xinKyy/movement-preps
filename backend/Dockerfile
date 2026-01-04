# Use official Node.js 22 Alpine image
FROM node:22-alpine AS base
WORKDIR /app

# Install dependencies
FROM base AS deps
COPY package.json package-lock.json* ./
COPY prisma ./prisma/
COPY prisma.config.ts ./

# Install all dependencies
RUN npm install

# Generate Prisma client
RUN npx prisma generate

# Production image
FROM base AS runner
WORKDIR /app

# Copy node_modules and prisma
COPY --from=deps /app/node_modules ./node_modules
COPY --from=deps /app/prisma ./prisma
COPY --from=deps /app/prisma.config.ts ./

# Copy source files
COPY package.json ./
COPY src ./src/
COPY tsconfig.json ./

# Default to API server, override with SERVICE env var
ENV SERVICE=api
ENV NODE_ENV=production

# Expose port for API service
EXPOSE 3000

# Start script based on SERVICE env var
CMD ["sh", "-c", "\
  if [ \"$SERVICE\" = 'api' ]; then \
    npx tsx src/index.ts; \
  elif [ \"$SERVICE\" = 'price-feeder' ]; then \
    npx tsx src/workers/priceFeederWorker.ts; \
  elif [ \"$SERVICE\" = 'liquidator' ]; then \
    npx tsx src/workers/liquidatorWorker.ts; \
  else \
    echo 'Unknown SERVICE: $SERVICE' && exit 1; \
  fi"]
