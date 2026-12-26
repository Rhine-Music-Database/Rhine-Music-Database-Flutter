import common from '@ohos.app.ability.common';
import fs from '@ohos.file.fs';
import hilog from '@ohos.hilog';
import socket from '@ohos.net.socket';
import util from '@ohos.util';
import resourceManager from '@ohos.resourceManager';
import nodeHost from 'librhine_node.so';
import { LOG_DOMAIN, LOG_TAG } from '../common/QtAppConstants';

interface TCPSendOptions {
  data: string;
  encoding?: string;
}

interface RequestParams {
  args: Object | null;
}

interface NodeRequestFrame {
  id: number;
  route: string;
  params: RequestParams;
  cookies: Record<string, Object>;
  env: Record<string, string>;
}

interface BodyPayload {
  code?: number;
  message?: string;
  errorKey?: string;
  value?: Object | null;
}

interface BridgeMessage {
  type?: string;
  session?: string;
  detail?: string;
  exitCode?: number;
  data?: string;
  id?: number;
  body?: BodyPayload;
  cookies?: Object[];
}

interface StartEnvironment {
  RHINE_USER_PLUGINS: string;
  RHINE_DISABLED_PLUGINS: string;
  RHINE_CLI_HOME: string;
  TMPDIR: string;
}

interface StartFrame {
  type: string;
  session: string;
  script: string;
  stderrLog: boolean;
  env: StartEnvironment;
}

interface InputFrame {
  type: string;
  session: string;
  data: string;
}

interface TokenFrame {
  token: string;
}

interface DisabledState {
  disabled?: string[];
}

export interface BridgeStatus {
  running: boolean;
  session: string;
  error: string;
  resources: string;
  plugins: string;
  worker: boolean;
}

export interface PluginReply {
  ok: boolean;
  value?: Object | null;
  error?: string;
  code?: number;
  cookies: Object[];
  secrets: Record<string, Object>;
}

interface PendingRequest {
  resolve: (value: PluginReply) => void;
  timer: number;
}

const HANDSHAKE_TIMEOUT_MS = 90_000;
const REQUEST_TIMEOUT_MS = 60_000;

export default class RhineNodeHost {
  private context: common.ApplicationContext;
  private server: socket.TCPSocketServer | null = null;
  private connection: socket.TCPSocketConnection | null = null;
  private session: string = '';
  private token: string = '';
  private starting: boolean = false;
  private workerOnline: boolean = false;
  private lastError: string = '';
  private lineBuffer: string = '';
  private requestSequence: number = 1;
  private startWaiters: ((online: boolean) => void)[] = [];
  private pending: Map<number, PendingRequest> = new Map<number, PendingRequest>();

  constructor(context: common.ApplicationContext) {
    this.context = context;
  }

  private root(): string {
    return `${this.context.filesDir}/resources`;
  }

  private pluginRoot(): string {
    return `${this.context.filesDir}/plugins`;
  }

  private cliHome(): string {
    return `${this.context.filesDir}/plugin-data/cli`;
  }

  private nodeTemp(): string {
    return `${this.context.cacheDir}/rhine-node`;
  }

  private runtimePath(): string {
    return `${this.root()}/MusicBridge/ios-runtime.cjs`;
  }

  private workerPath(): string {
    return `${this.root()}/MusicBridge/worker.cjs`;
  }

  private bridgeReady(): boolean {
    try {
      return fs.accessSync(this.runtimePath()) && fs.accessSync(this.workerPath());
    } catch {
      return false;
    }
  }

  private ensureBridgeExtracted(): boolean {
    if (this.bridgeReady()) {
      return true;
    }
    const resource = this.context.resourceManager;
    const targetRoot = `${this.root()}/MusicBridge`;
    try {
      hilog.info(LOG_DOMAIN, LOG_TAG, 'extracting MusicBridge to %{public}s', targetRoot);
      if (!fs.accessSync(targetRoot)) {
        fs.mkdirSync(targetRoot, true);
      }
      const copied = this.copyRawTreeSync(resource, '', targetRoot);
      if (!copied) {
        this.lastError = 'MusicBridge 资源解包失败';
        hilog.warn(LOG_DOMAIN, LOG_TAG, 'MusicBridge raw tree copy failed');
        return false;
      }
      hilog.info(LOG_DOMAIN, LOG_TAG, 'MusicBridge extracted: %{public}s', `${this.bridgeReady()}`);
      return this.bridgeReady();
    } catch (error) {
      this.lastError = `MusicBridge 资源解包失败：${error}`;
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'bridge extract failed: %{public}s', `${error}`);
      return false;
    }
  }

  private copyRawTreeSync(
    resource: resourceManager.ResourceManager,
    relative: string,
    destinationRoot: string,
  ): boolean {
    let children: string[];
    try {
      children = resource.getRawFileListSync(
        relative.length === 0 ? 'MusicBridge' : `MusicBridge/${relative}`,
      );
    } catch {
      return false;
    }
    if (children.length === 0) {
      return false;
    }
    for (const child of children) {
      const rawPath = relative.length === 0 ? child : `${relative}/${child}`;
      const destination = `${destinationRoot}/${rawPath}`;
      try {
        const bytes = resource.getRawFileContentSync(`MusicBridge/${rawPath}`);
        const file = fs.openSync(destination,
          fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
        fs.writeSync(file.fd, bytes.buffer);
        fs.closeSync(file);
      } catch (error) {
        const directory = `${destinationRoot}/${rawPath}`;
        try {
          if (!fs.accessSync(directory)) {
            fs.mkdirSync(directory, true);
          }
          this.copyRawTreeSync(resource, rawPath, destinationRoot);
        } catch (nestedError) {
          hilog.warn(LOG_DOMAIN, LOG_TAG,
            'raw copy failed path=%{public}s file=%{public}s nested=%{public}s',
            rawPath, `${error}`, `${nestedError}`);
        }
      }
    }
    return true;
  }

  private readDisabledPlugins(): string {
    try {
      const statePath = `${this.pluginRoot()}/plugins-state.json`;
      const content = fs.readTextSync(statePath);
      const state = JSON.parse(content) as DisabledState;
      if (state.disabled === undefined || !Array.isArray(state.disabled)) {
        return '';
      }
      return state.disabled.join(',');
    } catch {
      return '';
    }
  }

  private newToken(): string {
    return `${Date.now().toString(16)}-${Math.floor(Math.random() * 0x7fffffff).toString(16)}-${Math.floor(Math.random() * 0x7fffffff).toString(16)}`;
  }

  private newSession(): string {
    return `${Date.now().toString(16)}-${Math.floor(Math.random() * 0x7fffffff).toString(16)}`;
  }

  private startEnvironment(): StartEnvironment {
    return {
      RHINE_USER_PLUGINS: this.pluginRoot(),
      RHINE_DISABLED_PLUGINS: this.readDisabledPlugins(),
      RHINE_CLI_HOME: this.cliHome(),
      TMPDIR: this.nodeTemp(),
    };
  }

  private startFrame(session: string): StartFrame {
    return {
      type: 'start',
      session: session,
      script: this.workerPath(),
      stderrLog: true,
      env: this.startEnvironment(),
    };
  }

  private sendRaw(text: string): void {
    const connection = this.connection;
    if (connection === null) {
      return;
    }
    const options: TCPSendOptions = { data: text, encoding: 'utf-8' };
    connection.send(options).catch((error: Object) => {
      this.lastError = `插件通道写入失败：${error}`;
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'plugin bridge send failed: %{public}s', `${error}`);
    });
  }

  private sendJson(frame: Object): void {
    this.sendRaw(`${JSON.stringify(frame)}\n`);
  }

  private sendWorkerInput(payload: string): void {
    const bytes = new util.TextEncoder().encodeInto(`${payload}\n`);
    const encoded = new util.Base64Helper().encodeToStringSync(bytes);
    const frame: InputFrame = {
      type: 'input',
      session: this.session,
      data: encoded,
    };
    this.sendJson(frame);
  }

  private settleStart(online: boolean): void {
    const waiters = this.startWaiters;
    this.startWaiters = [];
    for (const waiter of waiters) {
      waiter(online);
    }
  }

  private waitForWorker(): Promise<boolean> {
    if (this.workerOnline) {
      return Promise.resolve(true);
    }
    if (!this.starting) {
      return Promise.resolve(false);
    }
    return new Promise<boolean>((resolve) => {
      let timer: number = -1;
      const waiter = (online: boolean): void => {
        if (timer >= 0) {
          clearTimeout(timer);
        }
        resolve(online);
      };
      this.startWaiters.push(waiter);
      timer = setTimeout(() => {
        this.startWaiters = this.startWaiters.filter((item) => item !== waiter);
        this.lastError = '插件运行时启动超时';
        resolve(false);
      }, HANDSHAKE_TIMEOUT_MS);
    });
  }

  private failPending(message: string): void {
    for (const pending of this.pending.values()) {
      clearTimeout(pending.timer);
      pending.resolve({ ok: false, error: message, cookies: [], secrets: {} });
    }
    this.pending.clear();
  }

  private handleWorkerLine(line: string): void {
    if (line.length === 0) {
      return;
    }
    let frame: BridgeMessage;
    try {
      frame = JSON.parse(line) as BridgeMessage;
    } catch {
      return;
    }
    if (frame.id === undefined) {
      return;
    }
    const pending = this.pending.get(frame.id);
    if (pending === undefined) {
      return;
    }
    this.pending.delete(frame.id);
    clearTimeout(pending.timer);
    const body: BodyPayload = frame.body ?? {};
    const code = body.code ?? 200;
    const cookies = frame.cookies ?? [];
    if (code !== 200) {
      const error = body.message ?? body.errorKey ?? `插件返回 ${code}`;
      pending.resolve({ ok: false, error: error, code: code, cookies: cookies, secrets: {} });
      return;
    }
    pending.resolve({ ok: true, value: body.value ?? null, cookies: cookies, secrets: {} });
  }

  private handleControlFrame(frame: BridgeMessage): void {
    if ((frame.session ?? '') !== this.session) {
      return;
    }
    const type = frame.type ?? '';
    if (type === 'started') {
      this.workerOnline = true;
      this.starting = false;
      this.lastError = '';
      this.settleStart(true);
      return;
    }
    if (type === 'error') {
      const detail = (frame.detail ?? '插件运行时错误').substring(0, 240);
      this.lastError = detail;
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'plugin runtime error: %{public}s', detail);
      if (!this.workerOnline) {
        this.starting = false;
        this.settleStart(false);
      }
      return;
    }
    if (type === 'finished') {
      this.workerOnline = false;
      this.starting = false;
      this.lastError = `插件 Worker 已退出（${frame.exitCode ?? -1}）`;
      this.settleStart(false);
      this.failPending(this.lastError);
      return;
    }
    if (type !== 'output' || (frame.data ?? '').length === 0) {
      return;
    }
    let bytes: Uint8Array;
    try {
      bytes = new util.Base64Helper().decodeSync(frame.data as string);
    } catch {
      return;
    }
    const decoder = util.TextDecoder.create('utf-8', { fatal: false, ignoreBOM: true });
    this.lineBuffer += decoder.decodeToString(bytes, { stream: true });
    let newline = this.lineBuffer.indexOf('\n');
    while (newline >= 0) {
      const line = this.lineBuffer.substring(0, newline);
      this.lineBuffer = this.lineBuffer.substring(newline + 1);
      this.handleWorkerLine(line);
      newline = this.lineBuffer.indexOf('\n');
    }
  }

  private onConnection(connection: socket.TCPSocketConnection): void {
    const previous = this.connection;
    if (previous !== null && previous.clientId !== connection.clientId) {
      connection.close().catch(() => {});
      return;
    }
    this.connection = connection;
    this.lineBuffer = '';
    connection.on('message', (info: socket.SocketMessageInfo) => {
      const decoder = util.TextDecoder.create('utf-8', { fatal: false, ignoreBOM: true });
      this.lineBuffer += decoder.decodeToString(new Uint8Array(info.message), { stream: false });
      let newline = this.lineBuffer.indexOf('\n');
      while (newline >= 0) {
        const line = this.lineBuffer.substring(0, newline);
        this.lineBuffer = this.lineBuffer.substring(newline + 1);
        let frame: BridgeMessage;
        try {
          frame = JSON.parse(line) as BridgeMessage;
        } catch {
          newline = this.lineBuffer.indexOf('\n');
          continue;
        }
        this.handleControlFrame(frame);
        newline = this.lineBuffer.indexOf('\n');
      }
    });
    connection.on('close', () => {
      if (this.connection === connection) {
        this.connection = null;
        this.workerOnline = false;
        this.starting = false;
        this.lastError = '插件通道已断开';
        this.settleStart(false);
        this.failPending(this.lastError);
      }
    });
    connection.on('error', (error: Object) => {
      this.lastError = `插件通道错误：${error}`;
    });
    const tokenFrame: TokenFrame = { token: this.token };
    this.sendJson(tokenFrame);
    this.sendJson(this.startFrame(this.session));
  }

  async ensureStarted(): Promise<void> {
    if (this.workerOnline && !this.starting) {
      return;
    }
    if (this.starting) {
      await this.waitForWorker();
      return;
    }
    if (this.connection !== null) {
      return;
    }
    if (!this.ensureBridgeExtracted()) {
      if (this.lastError.length === 0) {
        this.lastError = `缺少 MusicBridge 运行时：${this.runtimePath()}`;
      }
      return;
    }
    for (const directory of [this.pluginRoot(), this.cliHome(), this.nodeTemp()]) {
      if (!fs.accessSync(directory)) {
        fs.mkdirSync(directory, true);
      }
    }
    this.starting = true;
    this.workerOnline = false;
    this.lastError = '';
    hilog.info(LOG_DOMAIN, LOG_TAG, 'plugin bridge starting');
    this.token = this.newToken();
    this.session = this.newSession();
    const server = socket.constructTCPSocketServerInstance();
    this.server = server;
    server.on('connect', (connection: socket.TCPSocketConnection) => {
      this.onConnection(connection);
    });
    server.on('error', (error: Object) => {
      this.lastError = `插件监听失败：${error}`;
      this.starting = false;
      this.settleStart(false);
    });
    try {
      await server.listen({ address: '127.0.0.1', port: 0, family: 1 });
      const address = await server.getLocalAddress();
      const port = address.port ?? 0;
      if (port <= 0) {
        this.lastError = '无法获取插件桥端口';
        this.starting = false;
        return;
      }
      const launched = nodeHost.startNode(this.runtimePath(), `${port}`, this.token, this.root());
      if (!launched) {
        this.lastError = 'Node 运行时启动失败';
        hilog.warn(LOG_DOMAIN, LOG_TAG, 'nodeHost.startNode returned false');
        this.starting = false;
        return;
      }
      hilog.info(LOG_DOMAIN, LOG_TAG, 'nodeHost.startNode launched on port %{public}d', port);
      await this.waitForWorker();
    } catch (error) {
      this.lastError = `插件监听失败：${error}`;
      this.starting = false;
    }
  }

  status(): BridgeStatus {
    const result: BridgeStatus = {
      running: this.connection !== null && this.workerOnline && !this.starting,
      session: this.session,
      error: this.lastError,
      resources: this.root(),
      plugins: this.pluginRoot(),
      worker: this.bridgeReady(),
    };
    return result;
  }

  restart(): void {
    if (this.connection === null) {
      this.ensureStarted().catch((error: Object) => {
        this.lastError = `${error}`;
      });
      return;
    }
    this.session = this.newSession();
    this.workerOnline = false;
    this.starting = true;
    this.lastError = '';
    this.failPending('插件运行时已重载');
    this.sendJson(this.startFrame(this.session));
  }

  async request(
    provider: string,
    operation: string,
    args: Object | null,
    cookies: Record<string, Object>,
    environment: Record<string, string>,
    responseSecretKeys: string[],
  ): Promise<PluginReply> {
    await this.ensureStarted();
    if (!this.workerOnline || this.connection === null || this.starting) {
      return {
        ok: false,
        error: this.lastError.length > 0 ? this.lastError : '插件运行时不可用',
        cookies: [],
        secrets: {},
      };
    }
    const env: Record<string, string> = {};
    for (const key of Object.keys(environment)) {
      const value = environment[key];
      if (value.includes('$dataDir')) {
        const dataDir = `${this.context.filesDir}/plugin-data/${provider}`;
        if (!fs.accessSync(dataDir)) {
          fs.mkdirSync(dataDir, true);
        }
        env[key] = value.replace(/\$dataDir/g, dataDir);
      } else {
        env[key] = value;
      }
    }
    const id = this.requestSequence++;
    hilog.info(LOG_DOMAIN, LOG_TAG, 'plugin request id=%{public}d provider=%{public}s operation=%{public}s',
      id, provider, operation);
    const frame: NodeRequestFrame = {
      id: id,
      route: `/native/${provider}/${operation}`,
      params: { args: args },
      cookies: cookies,
      env: env,
    };
    const reply = await new Promise<PluginReply>((resolve) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        hilog.warn(LOG_DOMAIN, LOG_TAG, 'plugin request timeout id=%{public}d', id);
        resolve({
          ok: false,
          error: this.lastError.length > 0 ? this.lastError : '插件请求超时',
          cookies: [],
          secrets: {},
        });
      }, REQUEST_TIMEOUT_MS);
      this.pending.set(id, { resolve: resolve, timer: timer });
      this.sendWorkerInput(JSON.stringify(frame));
    });
    if (!reply.ok || responseSecretKeys.length > 0) {
      reply.secrets = {};
    }
    hilog.info(LOG_DOMAIN, LOG_TAG, 'plugin request reply id=%{public}d ok=%{public}s error=%{public}s',
      id, `${reply.ok}`, reply.error ?? '');
    return reply;
  }
}
