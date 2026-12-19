'use strict';

const fs = require('node:fs');
const path = require('node:path');
const Module = require('node:module');
const vm = require('node:vm');
const { pathToFileURL } = require('node:url');

const BLOCKED_MODULES = new Set([
    'cluster',
    'inspector',
    'inspector/promises',
    'repl',
    'dgram',
    'v8',
    'trace_events',
    'wasi',
    'puppeteer',
    'puppeteer-core',
    'playwright',
    'playwright-core',
]);

const BUILTIN_SET = new Set(Module.builtinModules.map((name) => name.replace(/^node:/, '')));

function normalizeSpecifier(specifier) {
    return String(specifier || '').replace(/^node:/, '');
}

function isInsideDirectory(parentReal, targetReal) {
    const relative = path.relative(parentReal, targetReal);
    return (
        Boolean(relative) &&
        relative !== '..' &&
        !relative.startsWith('..' + path.sep) &&
        !path.isAbsolute(relative)
    );
}

function createChildProcessStub() {
    const deny = () => {
        throw new Error('插件禁止启动外部进程');
    };
    return Object.freeze({
        exec: deny,
        execSync: deny,
        execFile: deny,
        execFileSync: deny,
        spawn: deny,
        spawnSync: deny,
        fork: deny,
    });
}

function createWorkerThreadsStub() {
    class DisabledWorker {
        constructor() {
            throw new Error('插件禁止创建工作线程');
        }
    }
    return Object.freeze({
        isMainThread: true,
        parentPort: null,
        workerData: null,
        threadId: 0,
        Worker: DisabledWorker,
    });
}

const CHILD_PROCESS_STUB = createChildProcessStub();
const WORKER_THREADS_STUB = createWorkerThreadsStub();

/**
 * 为插件入口构造受控的 require 函数：
 * 拦截高危模块与 .node 原生扩展，限制本地依赖不得越出插件目录，
 * 同时为已知官方插件顶层解构的 child_process / worker_threads 提供只读桩对象。
 */
function createGuardedRequire(entryReal, pluginRealDir) {
    const baseRequire = Module.createRequire(entryReal);
    const pluginCache = Object.create(null);

    function resolveGuarded(specifier) {
        const value = String(specifier || '');
        if (value.toLowerCase().endsWith('.node')) {
            throw new Error('插件禁止加载原生扩展');
        }
        const normalized = normalizeSpecifier(value);
        if (BLOCKED_MODULES.has(normalized)) {
            throw new Error('插件禁止加载受限模块: ' + value);
        }
        if (normalized === 'child_process' || normalized === 'worker_threads' || BUILTIN_SET.has(normalized)) {
            return value;
        }
        const resolved = baseRequire.resolve(value);
        if (resolved.toLowerCase().endsWith('.node')) {
            throw new Error('插件禁止加载原生扩展');
        }
        const resolvedReal = fs.realpathSync(resolved);
        if (!isInsideDirectory(pluginRealDir, resolvedReal)) {
            throw new Error('插件禁止加载目录外模块: ' + value);
        }
        return resolved;
    }

    function guardedRequire(specifier) {
        const value = String(specifier || '');
        if (value.toLowerCase().endsWith('.node')) {
            throw new Error('插件禁止加载原生扩展');
        }
        const normalized = normalizeSpecifier(value);
        if (BLOCKED_MODULES.has(normalized)) {
            throw new Error('插件禁止加载受限模块: ' + value);
        }
        if (normalized === 'child_process') {
            return CHILD_PROCESS_STUB;
        }
        if (normalized === 'worker_threads') {
            return WORKER_THREADS_STUB;
        }
        if (BUILTIN_SET.has(normalized)) {
            return baseRequire(value);
        }
        const resolved = resolveGuarded(value);
        // 供插件（如 netease）写入 require.cache 后由受控入口优先命中。
        if (Object.hasOwn(pluginCache, resolved)) {
            return pluginCache[resolved].exports;
        }
        return baseRequire(resolved);
    }

    guardedRequire.resolve = resolveGuarded;
    guardedRequire.cache = pluginCache;
    guardedRequire.extensions = baseRequire.extensions;
    guardedRequire.main = undefined;
    return guardedRequire;
}

/**
 * 在受控环境中加载插件入口模块，校验入口真实路径位于插件目录内。
 * 约束 .cjs 入口顶层 require。
 */
async function loadPluginModule(entryFile, pluginDirectory) {
    const pluginRealDir = fs.realpathSync(pluginDirectory);
    const entryReal = fs.realpathSync(entryFile);
    if (!isInsideDirectory(pluginRealDir, entryReal)) {
        throw new Error('插件入口越出插件目录');
    }
    if (entryReal.endsWith('.mjs')) {
        return import(pathToFileURL(entryReal).href);
    }
    const source = fs.readFileSync(entryReal, 'utf8');
    const pluginModule = new Module(entryReal);
    pluginModule.filename = entryReal;
    pluginModule.paths = Module._nodeModulePaths(path.dirname(entryReal));
    const guardedRequire = createGuardedRequire(entryReal, pluginRealDir);
    const compiled = vm.compileFunction(
        source,
        ['exports', 'require', 'module', '__filename', '__dirname'],
        { filename: entryReal },
    );
    compiled.call(
        pluginModule.exports,
        pluginModule.exports,
        guardedRequire,
        pluginModule,
        entryReal,
        path.dirname(entryReal),
    );
    pluginModule.loaded = true;
    return pluginModule.exports;
}

module.exports = { loadPluginModule };
