// Request W3C Keyboard Lock whenever noVNC enters fullscreen (Chromium-based
// browsers in a secure context: 127.0.0.1 or https://), and release it on exit,
// so system chords (Alt+Tab, Super+Space, Ctrl+W) reach the remote desktop.
(function () {
    if (!navigator.keyboard || typeof navigator.keyboard.lock !== 'function') return;
    function syncKeyboardLock() {
        if (document.fullscreenElement) {
            navigator.keyboard.lock().catch(function () {});
        } else if (typeof navigator.keyboard.unlock === 'function') {
            navigator.keyboard.unlock();
        }
    }
    document.addEventListener('fullscreenchange', syncKeyboardLock);
})();
