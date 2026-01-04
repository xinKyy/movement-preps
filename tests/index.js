#!/usr/bin/env node

/**
 * Movement Preps 测试套件
 * 
 * 运行方式:
 *   npm test                    # 运行所有测试
 *   npm run test:unit          # 仅运行单元测试
 *   npm run test:integration   # 仅运行集成测试
 */

const { runUnitTests } = require('./unit');
const { runIntegrationTests } = require('./integration');

const colors = {
  reset: '\x1b[0m',
  green: '\x1b[32m',
  red: '\x1b[31m',
  yellow: '\x1b[33m',
  blue: '\x1b[34m',
};

let totalTests = 0;
let passedTests = 0;
let failedTests = 0;

function log(message, color = 'reset') {
  console.log(`${colors[color]}${message}${colors.reset}`);
}

function logTest(name, passed, error = null) {
  totalTests++;
  if (passed) {
    passedTests++;
    log(`✓ ${name}`, 'green');
  } else {
    failedTests++;
    log(`✗ ${name}`, 'red');
    if (error) {
      log(`  Error: ${error.message}`, 'red');
      if (error.stack) {
        log(`  ${error.stack}`, 'red');
      }
    }
  }
}

async function runTests() {
  log('\n=== Movement Preps 测试套件 ===\n', 'blue');
  
  const args = process.argv.slice(2);
  const testType = args[0] || 'all';
  
  try {
    if (testType === 'all' || testType === 'unit') {
      log('运行单元测试...\n', 'yellow');
      await runUnitTests(logTest);
      log('');
    }
    
    if (testType === 'all' || testType === 'integration') {
      log('运行集成测试...\n', 'yellow');
      await runIntegrationTests(logTest);
      log('');
    }
    
    // 测试总结
    log('\n=== 测试总结 ===', 'blue');
    log(`总测试数: ${totalTests}`, 'reset');
    log(`通过: ${passedTests}`, 'green');
    log(`失败: ${failedTests}`, failedTests > 0 ? 'red' : 'green');
    
    if (failedTests > 0) {
      log('\n部分测试失败，请检查上述错误信息。', 'red');
      process.exit(1);
    } else {
      log('\n所有测试通过！', 'green');
      process.exit(0);
    }
  } catch (error) {
    log(`\n测试运行出错: ${error.message}`, 'red');
    if (error.stack) {
      log(error.stack, 'red');
    }
    process.exit(1);
  }
}

// 处理未捕获的异常
process.on('unhandledRejection', (reason, promise) => {
  log(`未处理的 Promise 拒绝: ${reason}`, 'red');
  process.exit(1);
});

// 运行测试
if (require.main === module) {
  runTests();
}

module.exports = { runTests };
