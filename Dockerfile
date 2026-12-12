# Stage 1 — builder
FROM node:20-alpine AS builder
# Pinned to the version the lockfile was made with: pnpm 11+ ignores the
# onlyBuiltDependencies list in package.json and refuses to install bcrypt.
RUN corepack enable && corepack prepare pnpm@10.32.1 --activate
WORKDIR /app
COPY package.json pnpm-lock.yaml ./
RUN pnpm install --frozen-lockfile
COPY . .
RUN pnpm run build

# Stage 2 — runner
FROM node:20-alpine AS runner
WORKDIR /app
COPY --from=builder /app/dist ./dist
COPY --from=builder /app/node_modules ./node_modules
COPY package.json ./
RUN mkdir -p uploads/certificates
EXPOSE 3000
CMD ["node", "dist/main.js"]
