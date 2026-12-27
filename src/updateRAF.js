function updateRAF(timestamp) {
    // 停止时可能还有一次浏览器回调排在队列里，直接丢弃即可。
    if (!this.isRunning) return;

    var interval = 1000 / 60;
    var nextFrame = this._fbwgNextFrame;

    // 首帧直接绘制。切回窗口或卡顿超过一帧时，丢弃积压的帧。
    if (nextFrame === undefined || timestamp - nextFrame >= interval) {
        nextFrame = timestamp;
    }

    // 给显示器的刷新时间留出 1.5 毫秒的抖动余量，避免误跳过一帧。
    if (timestamp + 1.5 >= nextFrame) {
        // 从计划时间往后推。在 144 Hz 下，有时隔两次刷新，有时隔三次。
        this._fbwgNextFrame = nextFrame + interval;

        // 沿用游戏原本的毫秒时间戳，让物理引擎读到两次实际更新的间隔。
        this.game.update(Math.floor(timestamp));
    }

    // 即使本次没有绘制，也要继续监听下一次刷新。更新过程中可能会暂停。
    if (this.isRunning) {
        this._timeOutID = window.requestAnimationFrame(this._onLoop);
    }
}
