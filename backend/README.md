# Movement Perps Backend

永续合约交易平台后端服务，包含 API 服务、价格喂价器和清算器。

## 技术栈

- **运行时**: Bun
- **Web框架**: Hono
- **ORM**: Prisma (PostgreSQL)
- **验证**: Zod + @hono/zod-validator
- **日志**: Pino
- **区块链SDK**: @aptos-labs/ts-sdk (Movement 兼容)

## 目录结构

```
src/
├── index.ts                 # API 服务入口
├── app.ts                   # Hono app 配置
├── config/
│   └── index.ts             # 配置读取
├── db/
│   └── client.ts            # Prisma 客户端
├── lib/
│   ├── chain.ts             # Movement SDK 封装
│   ├── logger.ts            # 日志模块
│   └── errors.ts            # 错误定义
├── middleware/
│   ├── errorHandler.ts      # 统一错误处理
│   └── auth.ts              # API Key 认证
├── routes/
│   ├── health.ts            # GET /health
│   ├── markets.ts           # GET /markets
│   ├── prices.ts            # GET/POST /prices
│   ├── positions.ts         # GET /positions
│   ├── orders.ts            # POST /orders
│   ├── liquidations.ts      # POST /liquidations
│   └── events.ts            # GET /events
├── schemas/
│   ├── common.ts            # 通用 Schema
│   ├── orders.ts            # 订单 Schema
│   └── prices.ts            # 价格 Schema
├── services/
│   ├── priceFeeder.ts       # 价格喂价器
│   ├── eventListener.ts     # 事件监听器
│   └── liquidator.ts        # 清算器
└── workers/
    ├── priceFeederWorker.ts # 价格喂价器进程
    └── liquidatorWorker.ts  # 清算器进程
```

## 快速开始

### 1. 安装依赖

```bash
bun install
```

### 2. 配置环境变量

```bash
cp .env.example .env
# 编辑 .env 填入你的配置
```

### 3. 设置数据库

```bash
# 推送 schema 到数据库 (开发环境)
bun run db:push

# 或使用 migration (生产环境)
bun run db:migrate

# 生成 Prisma 客户端
bun run db:generate

# 导入种子数据 (可选)
bun run db:seed
```

### 4. 启动服务

```bash
# 开发模式 (仅 API)
bun run dev

# 生产模式 (仅 API)
bun run start

# 价格喂价器 (独立进程)
bun run price-feeder

# 清算器 (独立进程)
bun run liquidator

# 全部一起运行 (开发用)
bun run dev:all
```

## API 文档

### 响应格式

所有 API 返回统一的 JSON 格式：

```json
// 成功
{
  "data": { ... },
  "error": null
}

// 失败
{
  "data": null,
  "error": {
    "code": "ERROR_CODE",
    "message": "Error description",
    "details": { ... }
  }
}
```

### 路由列表

| 方法 | 路由 | 描述 | 认证 |
|------|------|------|------|
| GET | `/health` | 健康检查 | - |
| GET | `/markets` | 市场列表 | - |
| GET | `/markets/:id` | 市场详情 | - |
| GET | `/prices` | 最近价格 | - |
| POST | `/prices` | 写入价格 | API Key |
| GET | `/positions` | 持仓列表 | - |
| GET | `/positions/:id` | 持仓详情 | - |
| POST | `/orders` | 开仓 | - |
| POST | `/orders/close` | 平仓 | - |
| GET | `/liquidations` | 清算日志 | - |
| POST | `/liquidations/:id/trigger` | 触发清算 | API Key |
| GET | `/events` | 链上事件 | - |
| GET | `/events/cursor` | 事件游标 | - |

### 请求示例

#### 获取市场列表

```bash
curl http://localhost:3000/markets
```

#### 开仓

```bash
curl -X POST http://localhost:3000/orders \
  -H "Content-Type: application/json" \
  -d '{
    "userAddr": "0x1234...",
    "marketId": 0,
    "side": "LONG",
    "margin": 1000,
    "leverage": 10,
    "slippage": 0.01
  }'
```

#### 获取持仓

```bash
curl "http://localhost:3000/positions?user=0x1234...&status=OPEN"
```

#### 写入价格 (需要 API Key)

```bash
curl -X POST http://localhost:3000/prices \
  -H "Content-Type: application/json" \
  -H "x-api-key: your-secret-api-key" \
  -d '{
    "marketId": 0,
    "price": 100000,
    "source": "admin"
  }'
```

## 配置说明

| 环境变量 | 说明 | 默认值 |
|----------|------|--------|
| `DATABASE_URL` | PostgreSQL 连接字符串 | - |
| `CHAIN_RPC_URL` | Movement RPC URL | testnet |
| `CHAIN_INDEXER_URL` | Movement Indexer URL | testnet |
| `MODULE_ADDRESS` | 合约模块地址 | - |
| `ORACLE_ADDRESS` | Oracle 地址 | - |
| `ADMIN_PRIVATE_KEY` | 管理员私钥 (喂价用) | - |
| `LIQUIDATOR_PRIVATE_KEY` | 清算器私钥 | - |
| `BINANCE_API_URL` | Binance API URL | api.binance.com |
| `PRICE_UPDATE_INTERVAL` | 价格更新间隔 (ms) | 30000 |
| `PRICE_DEVIATION_THRESHOLD` | 价格偏差阈值 | 0.005 |
| `LIQUIDATOR_POLL_INTERVAL` | 清算检查间隔 (ms) | 5000 |
| `API_PORT` | API 端口 | 3000 |
| `API_KEY_SECRET` | 管理接口 API Key | - |
| `LOG_LEVEL` | 日志级别 | info |

## 服务说明

### 价格喂价器 (priceFeeder)

- 周期性从 Binance API 拉取价格
- 检测价格偏差超过阈值时更新
- 同时写入数据库和链上 Oracle
- 支持多市场并行更新

### 清算器 (liquidator)

- 监控所有开放仓位的健康度
- 健康度 < 1 时触发清算
- 写入清算日志供前端展示
- 包含事件监听器同步链上状态

## 开发命令

```bash
# 类型检查
bun run typecheck

# 打开 Prisma Studio
bun run db:studio

# 格式化代码
bun run format
```

## License

MIT
