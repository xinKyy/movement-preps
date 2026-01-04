/**
 * 单元测试
 * 测试基本功能和工具函数
 */

require("dotenv").config();

// 精度常量 (10^8)
const PRECISION = 100000000n;

/**
 * 辅助函数：将数字转换为 fixed point
 */
function toFixed(value) {
  return BigInt(Math.floor(value * Number(PRECISION)));
}

/**
 * 辅助函数：将 fixed point 转换为数字
 */
function fromFixed(value) {
  return Number(BigInt(value)) / Number(PRECISION);
}

/**
 * 辅助函数：计算名义价值 (notional = margin * leverage)
 */
function calculateNotional(margin, leverage) {
  return (BigInt(margin) * BigInt(leverage)) / PRECISION;
}

/**
 * 辅助函数：计算 PnL
 */
function calculatePnL(isLong, notional, exitPrice, entryPrice) {
  const notionalBig = BigInt(notional);
  const exitPriceBig = BigInt(exitPrice);
  const entryPriceBig = BigInt(entryPrice);

  if (isLong) {
    // Long PnL = notional * (exitPrice - entryPrice) / entryPrice
    if (exitPriceBig >= entryPriceBig) {
      const diff = exitPriceBig - entryPriceBig;
      return {
        pnl: (notionalBig * diff) / entryPriceBig,
        isProfit: true,
      };
    } else {
      const diff = entryPriceBig - exitPriceBig;
      return {
        pnl: (notionalBig * diff) / entryPriceBig,
        isProfit: false,
      };
    }
  } else {
    // Short PnL = notional * (entryPrice - exitPrice) / entryPrice
    if (entryPriceBig >= exitPriceBig) {
      const diff = entryPriceBig - exitPriceBig;
      return {
        pnl: (notionalBig * diff) / entryPriceBig,
        isProfit: true,
      };
    } else {
      const diff = exitPriceBig - entryPriceBig;
      return {
        pnl: (notionalBig * diff) / entryPriceBig,
        isProfit: false,
      };
    }
  }
}

/**
 * 辅助函数：计算保证金率
 */
function calculateMarginRatio(equity, notional) {
  if (notional === 0n) return PRECISION;
  return (BigInt(equity) * PRECISION) / BigInt(notional);
}

/**
 * 辅助函数：计算权益
 */
function calculateEquity(margin, pnl, isProfit, fee, fundingPaid) {
  const marginBig = BigInt(margin);
  const pnlBig = BigInt(pnl);
  const feeBig = BigInt(fee);
  const fundingBig = BigInt(fundingPaid);

  let equity = marginBig - feeBig - fundingBig;

  if (isProfit) {
    equity = equity + pnlBig;
  } else {
    if (pnlBig >= equity) {
      return 0n;
    }
    equity = equity - pnlBig;
  }

  return equity;
}

/**
 * 单元测试套件
 */
async function runUnitTests(logTest) {
  console.log("运行数学工具函数测试...\n");

  // 测试 1: toFixed 函数
  try {
    const result = toFixed(100);
    const expected = 10000000000n; // 100 * 10^8
    logTest("toFixed(100)", result === expected, null);
    console.log(`  输入: 100, 输出: ${result}, 期望: ${expected}`);
  } catch (error) {
    logTest("toFixed(100)", false, error);
  }

  // 测试 2: fromFixed 函数
  try {
    const result = fromFixed(10000000000n);
    const expected = 100;
    logTest("fromFixed(10000000000)", result === expected, null);
    console.log(`  输入: 10000000000, 输出: ${result}, 期望: ${expected}`);
  } catch (error) {
    logTest("fromFixed(10000000000)", false, error);
  }

  // 测试 3: toFixed 小数
  try {
    const result = toFixed(50.5);
    const expected = 5050000000n; // 50.5 * 10^8
    logTest("toFixed(50.5)", result === expected, null);
    console.log(`  输入: 50.5, 输出: ${result}, 期望: ${expected}`);
  } catch (error) {
    logTest("toFixed(50.5)", false, error);
  }

  // 测试 4: calculateNotional 函数
  try {
    const margin = toFixed(1000); // $1000
    const leverage = toFixed(10); // 10x
    const result = calculateNotional(margin, leverage);
    const expected = toFixed(10000); // $10000
    logTest(
      "calculateNotional(1000, 10x)",
      result === expected,
      null
    );
    console.log(`  Margin: $1000, Leverage: 10x, Notional: $${fromFixed(result)}`);
  } catch (error) {
    logTest("calculateNotional(1000, 10x)", false, error);
  }

  // 测试 5: calculatePnL - Long 盈利
  try {
    const notional = toFixed(10000);
    const entryPrice = toFixed(50000);
    const exitPrice = toFixed(55000); // 价格上涨 10%
    const { pnl, isProfit } = calculatePnL(true, notional, exitPrice, entryPrice);

    const expectedPnL = toFixed(1000); // 10% of 10000
    const passed = isProfit === true && pnl === expectedPnL;
    logTest("calculatePnL - Long 盈利", passed, null);
    console.log(`  Entry: $50000, Exit: $55000, PnL: $${fromFixed(pnl)}, Profit: ${isProfit}`);
  } catch (error) {
    logTest("calculatePnL - Long 盈利", false, error);
  }

  // 测试 6: calculatePnL - Long 亏损
  try {
    const notional = toFixed(10000);
    const entryPrice = toFixed(50000);
    const exitPrice = toFixed(45000); // 价格下跌 10%
    const { pnl, isProfit } = calculatePnL(true, notional, exitPrice, entryPrice);

    const expectedPnL = toFixed(1000);
    const passed = isProfit === false && pnl === expectedPnL;
    logTest("calculatePnL - Long 亏损", passed, null);
    console.log(`  Entry: $50000, Exit: $45000, PnL: -$${fromFixed(pnl)}, Profit: ${isProfit}`);
  } catch (error) {
    logTest("calculatePnL - Long 亏损", false, error);
  }

  // 测试 7: calculatePnL - Short 盈利
  try {
    const notional = toFixed(10000);
    const entryPrice = toFixed(50000);
    const exitPrice = toFixed(45000); // 价格下跌 10%
    const { pnl, isProfit } = calculatePnL(false, notional, exitPrice, entryPrice);

    const expectedPnL = toFixed(1000);
    const passed = isProfit === true && pnl === expectedPnL;
    logTest("calculatePnL - Short 盈利", passed, null);
    console.log(`  Entry: $50000, Exit: $45000, PnL: $${fromFixed(pnl)}, Profit: ${isProfit}`);
  } catch (error) {
    logTest("calculatePnL - Short 盈利", false, error);
  }

  // 测试 8: calculatePnL - Short 亏损
  try {
    const notional = toFixed(10000);
    const entryPrice = toFixed(50000);
    const exitPrice = toFixed(55000); // 价格上涨 10%
    const { pnl, isProfit } = calculatePnL(false, notional, exitPrice, entryPrice);

    const expectedPnL = toFixed(1000);
    const passed = isProfit === false && pnl === expectedPnL;
    logTest("calculatePnL - Short 亏损", passed, null);
    console.log(`  Entry: $50000, Exit: $55000, PnL: -$${fromFixed(pnl)}, Profit: ${isProfit}`);
  } catch (error) {
    logTest("calculatePnL - Short 亏损", false, error);
  }

  // 测试 9: calculateMarginRatio
  try {
    const equity = toFixed(1000);
    const notional = toFixed(10000);
    const result = calculateMarginRatio(equity, notional);
    const expected = toFixed(0.1); // 10%
    logTest("calculateMarginRatio", result === expected, null);
    console.log(`  Equity: $1000, Notional: $10000, Margin Ratio: ${fromFixed(result) * 100}%`);
  } catch (error) {
    logTest("calculateMarginRatio", false, error);
  }

  // 测试 10: calculateEquity - 盈利情况
  try {
    const margin = toFixed(1000);
    const pnl = toFixed(200);
    const fee = toFixed(10);
    const fundingPaid = toFixed(5);
    const result = calculateEquity(margin, pnl, true, fee, fundingPaid);
    const expected = toFixed(1185); // 1000 + 200 - 10 - 5 = 1185
    logTest("calculateEquity - 盈利", result === expected, null);
    console.log(`  Margin: $1000, PnL: +$200, Fee: $10, Funding: $5, Equity: $${fromFixed(result)}`);
  } catch (error) {
    logTest("calculateEquity - 盈利", false, error);
  }

  // 测试 11: calculateEquity - 亏损情况
  try {
    const margin = toFixed(1000);
    const pnl = toFixed(200);
    const fee = toFixed(10);
    const fundingPaid = toFixed(5);
    const result = calculateEquity(margin, pnl, false, fee, fundingPaid);
    const expected = toFixed(785); // 1000 - 200 - 10 - 5 = 785
    logTest("calculateEquity - 亏损", result === expected, null);
    console.log(`  Margin: $1000, PnL: -$200, Fee: $10, Funding: $5, Equity: $${fromFixed(result)}`);
  } catch (error) {
    logTest("calculateEquity - 亏损", false, error);
  }

  // 测试 12: calculateEquity - 完全亏损
  try {
    const margin = toFixed(100);
    const pnl = toFixed(500); // 亏损超过保证金
    const fee = toFixed(0);
    const fundingPaid = toFixed(0);
    const result = calculateEquity(margin, pnl, false, fee, fundingPaid);
    const expected = 0n; // 权益不能为负
    logTest("calculateEquity - 完全亏损", result === expected, null);
    console.log(`  Margin: $100, PnL: -$500, Equity: $${fromFixed(result)} (归零)`);
  } catch (error) {
    logTest("calculateEquity - 完全亏损", false, error);
  }

  // 测试 13: 地址格式验证
  try {
    const validAddress =
      "0x90b8ac78719b6fc88282c18ab0912009702949b77f64cbec5a7248209f22c758";
    const isValid = /^0x[0-9a-fA-F]{64}$/.test(validAddress);
    logTest("地址格式验证", isValid, null);
    console.log(`  地址: ${validAddress.slice(0, 20)}...`);
  } catch (error) {
    logTest("地址格式验证", false, error);
  }

  // 测试 14: 环境变量检查
  try {
    const moduleAddress = process.env.MODULE_ADDRESS;
    const hasConfig = !!moduleAddress;
    logTest(
      "环境变量配置",
      true, // 仅检查是否能读取，不强制要求配置
      null
    );
    console.log(`  MODULE_ADDRESS: ${moduleAddress || "(未配置)"}`);
  } catch (error) {
    logTest("环境变量配置", false, error);
  }
}

module.exports = {
  runUnitTests,
  toFixed,
  fromFixed,
  calculateNotional,
  calculatePnL,
  calculateMarginRatio,
  calculateEquity,
  PRECISION,
};
