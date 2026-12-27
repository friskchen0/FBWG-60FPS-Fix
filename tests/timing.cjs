// 只测试补丁自己的调度逻辑，无需安装游戏或第三方依赖。
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname, '../src/updateRAF.js'), 'utf8');

function createLoop() {
    // 用手动时钟代替浏览器。每一次刷新最多只能有一个回调排队。
    let pending = null;
    const window = {
        requestAnimationFrame(callback) {
            assert.equal(pending, null);
            pending = callback;
            return 1;
        }
    };
    const updateRAF = vm.runInNewContext('(' + source + ')', { window });
    const frames = [];
    const loop = {
        isRunning: true,
        game: { update: time => frames.push(time) },
        _onLoop: time => updateRAF.call(loop, time)
    };

    pending = loop._onLoop;
    function refresh(time) {
        const callback = pending;
        pending = null;
        callback(time);
        assert.equal(Boolean(pending), loop.isRunning);
    }
    return { loop, frames, refresh };
}

function simulate(hz, withJitter) {
    const { frames, refresh } = createLoop();
    const seconds = 60;
    let seed = 42;
    for (let i = 0; i < Math.round(seconds * hz); i++) {
        // 固定随机种子，让每次测试使用相同的时间偏差。
        seed = seed * 16807 % 2147483647;
        const jitter = withJitter ? (seed / 2147483647 - 0.5) * 1.5 : 0;
        refresh(100 + i * 1000 / hz + jitter);
    }
    const fps = frames.length / seconds;
    assert.ok(Math.abs(fps - Math.min(60, hz)) < 0.05, hz + ' Hz, FPS = ' + fps);
    for (let i = 1; i < frames.length; i++) {
        assert.ok(frames[i] > frames[i - 1]);
    }
    return fps.toFixed(2);
}

for (const hz of [30, 59.94, 60, 75, 90, 100, 119.88, 120, 144, 165, 180, 240, 360, 500]) {
    console.log(hz + ' Hz | FPS ' + simulate(hz, false) + ' | jitter ' + simulate(hz, true));
}

// 暂停五秒后只更新一次。停止循环时，已排队的回调不能再次启动它。
const { loop, frames, refresh } = createLoop();
for (const time of [0, 5, 17, 5017, 5020, 5034]) refresh(time);
assert.deepEqual(frames, [0, 17, 5017, 5034]);
loop.isRunning = false;
refresh(5051);
assert.equal(frames.length, 4);

// 处理某一帧时退出游戏，也应立即停止调度。
const closing = createLoop();
closing.loop.game.update = () => { closing.loop.isRunning = false; };
closing.refresh(0);
console.log('OK');
