# Railway 部署指南

本项目包含 3 个服务，部署到 Railway 上作为独立的 services。

## 架构

```
┌─────────────────────────────────────────────────────────┐
│                    Railway Project                       │
├─────────────────┬─────────────────┬─────────────────────┤
│   API Server    │  Price Feeder   │     Liquidator      │
│   (port 3000)   │    (worker)     │      (worker)       │
├─────────────────┴─────────────────┴─────────────────────┤
│                    PostgreSQL                            │
└─────────────────────────────────────────────────────────┘
```

## 部署步骤

### 1. 创建 Railway 项目

```bash
# 安装 Railway CLI
npm install -g @railway/cli

# 登录
railway login

# 创建项目
railway init
```

### 2. 添加 PostgreSQL 数据库

在 Railway Dashboard 中：
1. 点击 "New" → "Database" → "PostgreSQL"
2. 等待数据库创建完成
3. 复制 `DATABASE_URL` 环境变量

### 3. 部署 3 个服务

#### 方法 A: 使用 Railway Dashboard (推荐)

1. **创建 API Server 服务**
   - New → GitHub Repo → 选择此仓库
   - Settings:
     - Root Directory: `backend`
     - Start Command: `bun run start`
   - Variables: 添加环境变量 (见下方)

2. **创建 Price Feeder 服务**
   - New → GitHub Repo → 选择同一仓库
   - Settings:
     - Root Directory: `backend`
     - Start Command: `bun run src/workers/priceFeederWorker.ts`
   - Variables: 添加环境变量

3. **创建 Liquidator 服务**
   - New → GitHub Repo → 选择同一仓库
   - Settings:
     - Root Directory: `backend`
     - Start Command: `bun run src/workers/liquidatorWorker.ts`
   - Variables: 添加环境变量

#### 方法 B: 使用 Dockerfile

每个服务使用相同的 Dockerfile，通过 `SERVICE` 环境变量区分：

| 服务 | SERVICE 环境变量 |
|------|-----------------|
| API Server | `api` |
| Price Feeder | `price-feeder` |
| Liquidator | `liquidator` |

### 4. 配置环境变量

所有服务需要以下共享变量（可使用 Railway 的 Shared Variables）：

```env
# 数据库 (Railway 会自动注入)
DATABASE_URL=${{Postgres.DATABASE_URL}}

# 链配置
CHAIN_RPC_URL=https://testnet.movementnetwork.xyz/v1
CHAIN_INDEXER_URL=https://indexer.testnet.movementnetwork.xyz/v1/graphql

# 合约地址
MODULE_ADDRESS=<your_module_address>
ORACLE_ADDRESS=<your_oracle_address>

# 私钥 (敏感信息)
ADMIN_PRIVATE_KEY=<your_admin_private_key>
LIQUIDATOR_PRIVATE_KEY=<your_liquidator_private_key>

# API 配置
API_KEY_SECRET=<your_api_key_secret>
LOG_LEVEL=info
```

**各服务特定变量：**

| 服务 | 特定变量 |
|------|---------|
| API Server | `API_PORT=3000` (Railway 自动设置 PORT) |
| Price Feeder | `PRICE_UPDATE_INTERVAL=30000` |
| Liquidator | `LIQUIDATOR_POLL_INTERVAL=5000` |

### 5. 数据库迁移

部署后运行数据库迁移：

```bash
# 进入项目
railway link

# 运行迁移
railway run bunx prisma db push

# 运行种子数据
railway run bun run db:seed
```

### 6. 配置域名 (仅 API Server)

1. 在 API Server 服务设置中
2. Settings → Networking → Generate Domain
3. 或添加自定义域名

## 服务说明

| 服务 | 描述 | 端口 | 健康检查 |
|------|------|------|----------|
| API Server | REST API 服务 | 3000 | `/health` |
| Price Feeder | 从 Binance 获取价格并更新 | - | - |
| Liquidator | 监控并执行清算 | - | - |

## 监控

- Railway Dashboard 提供日志查看
- 使用 `/health` 端点监控 API 状态
- 配置 Railway 的告警功能

## 扩展

```bash
# 水平扩展 API Server
railway service api-server --replicas 2
```

## 常见问题

### Q: 数据库连接失败
确保 `DATABASE_URL` 正确引用了 PostgreSQL 服务：
```
${{Postgres.DATABASE_URL}}
```

### Q: 服务无法启动
检查日志：
```bash
railway logs
```

### Q: Price Feeder 无法获取价格
确保 Binance API 可访问，检查网络配置。

## 成本估算

| 服务 | 预估月费 |
|------|---------|
| PostgreSQL | $5+ |
| API Server | $5+ |
| Price Feeder | $5+ |
| Liquidator | $5+ |
| **总计** | **~$20+** |

*实际费用取决于使用量*
