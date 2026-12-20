#!/usr/bin/env node
// 把 .src/webtorrent-mpv-hook 的源码同步到运行位置：
//   .src/webtorrent-mpv-hook/webtorrent.js      -> portable_config/scripts/webtorrent.js（mpv 侧脚本）
//   .src/webtorrent-mpv-hook/webtorrent.node.js -> node/node_modules/webtorrent-mpv-hook/build/webtorrent.node.js（Node 侧部署副本）
// 并确保 .src/webtorrent-mpv-hook/node_modules 联接存在（指向 node 的 node_modules，供直接运行 src 脚本时解析依赖）。
//
// 用法：node .src/webtorrent-mpv-hook/sync.mjs
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, '..', '..');

const copies = [
    ['webtorrent.js', 'portable_config/scripts/webtorrent.js'],
    ['webtorrent.node.js', 'node/node_modules/webtorrent-mpv-hook/build/webtorrent.node.js'],
];

let failed = false;
for (const [src, dst] of copies) {
    const from = path.join(here, src);
    const to = path.join(root, dst);
    try {
        fs.mkdirSync(path.dirname(to), { recursive: true });
        fs.copyFileSync(from, to);
        console.log('同步：', dst);
    } catch (e) {
        failed = true;
        console.error('同步失败：', dst, e.message);
    }
}

// 确保依赖联接：<src>/node_modules -> <root>/node/node_modules/webtorrent-mpv-hook/node_modules
const linkPath = path.join(here, 'node_modules');
const targetPath = path.join(root, 'node', 'node_modules', 'webtorrent-mpv-hook', 'node_modules');
try {
    if (!fs.existsSync(linkPath) && fs.existsSync(targetPath)) {
        fs.symlinkSync(targetPath, linkPath, 'junction');
        console.log('已创建依赖联接：.src/webtorrent-mpv-hook/node_modules');
    }
} catch (e) {
    failed = true;
    console.error('创建依赖联接失败：', e.message);
}

process.exit(failed ? 1 : 0);
