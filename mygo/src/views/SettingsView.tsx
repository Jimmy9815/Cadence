import type { Stage } from "../api/client";
import { SortableList, SortableRow } from "../components/SortableList";
import { BoardTooltip } from "../components/BoardTooltip";
import React, { useEffect, useState } from "react";
import {
  Bell,
  Circle,
  Copy,
  Download,
  Eye,
  EyeOff,
  LayoutGrid,
  Moon,
  Plus,
  RefreshCw,
  Server,
  Settings,
  Sparkles,
  Sun,
  Terminal,
} from "lucide-react";
import {
  activeTransportMode,
  cadenceAPI,
  desktopAPI,
  getRemoteServerToken,
  getRemoteServerURL,
  subscribeUpdateProgress,
  type ResolvedKey,
  type UpdateCheckResult,
  type UpdateProgressPayload,
} from "../api/client";
import { useStore, type SettingsPage } from "../state/store";
import { SidebarNavRow } from "./SidebarView";
import { BoardDropdown, DisclosureMark, PanelRow } from "../components/BoardDropdown";
import { Badge, BoardButton, BoardSwitch, DialogInput } from "../components/Controls";
import {
  ARCHIVE_PERIODS,
  isMacPlatform,
  LEAD_OPTIONS,
  stageColor,
  UPCOMING_OPTIONS,
} from "../utils/format";

const PAGES: { id: SettingsPage; title: string; detail: string; icon: React.ReactNode }[] = [
  {
    id: "general",
    title: "通用",
    detail: "外观模式、启动视图、数据同步与系统集成",
    icon: <Settings className="h-3.5 w-3.5" />,
  },
  {
    id: "ai",
    title: "AI 解析",
    detail: "DeepSeek API 配置与订单智能解析",
    icon: <Sparkles className="h-3.5 w-3.5" />,
  },
  {
    id: "boards",
    title: "看板与归档",
    detail: "各看板阶段、自动归档周期与归档库管理",
    icon: <LayoutGrid className="h-3.5 w-3.5" />,
  },
  {
    id: "notifications",
    title: "通知与提醒",
    detail: "交期提醒时机与菜单栏临期窗口",
    icon: <Bell className="h-3.5 w-3.5" />,
  },
];

const APPEARANCE_MODES = [
  {
    id: "system",
    title: "跟随系统",
    summary: "自动适配操作系统外观",
    icon: <Circle className="h-4 w-4" />,
  },
  {
    id: "light",
    title: "浅色模式",
    summary: "始终使用浅色界面",
    icon: <Sun className="h-4 w-4" />,
  },
  {
    id: "dark",
    title: "深色模式",
    summary: "始终使用深色界面",
    icon: <Moon className="h-4 w-4" />,
  },
];

export function SettingsView() {
  const store = useStore();
  const page = store.settingsPage;
  const pageMeta = PAGES.find((p) => p.id === page) ?? PAGES[0]!;

  // AI settings state
  const [keyStatus, setKeyStatus] = useState<ResolvedKey>({
    source: "none",
    masked: "",
    status: "未配置 API Key",
  });
  const [customKey, setCustomKey] = useState("");
  const [revealKey, setRevealKey] = useState(false);
  const [baseURLDraft, setBaseURLDraft] = useState(store.preferences.deepSeekBaseURL);
  const [modelDraft, setModelDraft] = useState(store.preferences.deepSeekModel);
  const [testing, setTesting] = useState(false);
  const [feedback, setFeedback] = useState("");

  // System & transport state
  const [loginError, setLoginError] = useState<string | null>(null);
  const [serverInput, setServerInput] = useState(() => getRemoteServerURL());
  const [tokenInput, setTokenInput] = useState(() => getRemoteServerToken());
  const [connecting, setConnecting] = useState(false);

  // Desktop updater state
  const [updateInfo, setUpdateInfo] = useState<UpdateCheckResult | null>(null);
  const [checkingUpdate, setCheckingUpdate] = useState(false);
  const [installingUpdate, setInstallingUpdate] = useState(false);
  const [updateInstalled, setUpdateInstalled] = useState(false);
  const [updateProgress, setUpdateProgress] = useState<UpdateProgressPayload | null>(null);
  const [updateErr, setUpdateErr] = useState("");

  useEffect(() => {
    if (page !== "general") return;
    void desktopAPI.getUpdateStatus().then(setUpdateInfo).catch(() => {});
    return subscribeUpdateProgress(setUpdateProgress);
  }, [page]);

  const handleCheckUpdates = async () => {
    setCheckingUpdate(true);
    setUpdateErr("");
    try {
      const res = await desktopAPI.checkForUpdates();
      setUpdateInfo(res);
    } catch (e) {
      setUpdateErr(e instanceof Error ? e.message : String(e));
    } finally {
      setCheckingUpdate(false);
    }
  };

  const handleInstallUpdate = async () => {
    setInstallingUpdate(true);
    setUpdateErr("");
    setUpdateProgress(null);
    try {
      await desktopAPI.installUpdate();
      setUpdateInstalled(true);
      store.showNotice("更新已安装，重启后生效");
    } catch (e) {
      setUpdateErr(e instanceof Error ? e.message : String(e));
    } finally {
      setInstallingUpdate(false);
    }
  };

  const mcpSnippet = (() => {
    const remoteURL = getRemoteServerURL();
    const args = remoteURL
      ? ["mcp", "--server", remoteURL, "--token", "<YOUR_TOKEN>"]
      : ["mcp"];
    return JSON.stringify(
      {
        mcpServers: {
          cadence: {
            command: "/Applications/Cadence.app/Contents/MacOS/Cadence",
            args,
          },
        },
      },
      null,
      2
    );
  })();

  useEffect(() => {
    setServerInput(getRemoteServerURL());
    setTokenInput(getRemoteServerToken());
  }, [store.desktopInfo.remoteURL]);

  useEffect(() => {
    setBaseURLDraft(store.preferences.deepSeekBaseURL);
  }, [store.preferences.deepSeekBaseURL]);

  useEffect(() => {
    setModelDraft(store.preferences.deepSeekModel);
  }, [store.preferences.deepSeekModel]);

  const commitBaseURL = () => {
    const trimmed = baseURLDraft.trim();
    const target = trimmed || "https://api.deepseek.com";
    setBaseURLDraft(target);
    if (target !== store.preferences.deepSeekBaseURL) {
      void store.updatePreferences({ deepSeekBaseURL: target });
    }
  };

  const commitModel = () => {
    const trimmed = modelDraft.trim();
    const target = trimmed || "deepseek-chat";
    setModelDraft(target);
    if (target !== store.preferences.deepSeekModel) {
      void store.updatePreferences({ deepSeekModel: target });
    }
  };

  const refreshKeyStatus = async () => {
    try {
      const st = await cadenceAPI.getDeepSeekKeyStatus();
      setKeyStatus(st);
    } catch {
      // ignore
    }
  };

  useEffect(() => {
    if (page === "ai") {
      void refreshKeyStatus();
    }
  }, [page]);

  const saveKey = async (val: string) => {
    try {
      const st = await cadenceAPI.saveDeepSeekKey(val);
      setKeyStatus(st);
      setCustomKey("");
      setRevealKey(false);
      setFeedback(val.trim() === "" ? "已清除自定义 Key" : "Key 已保存");
    } catch (e) {
      setFeedback(e instanceof Error ? e.message : String(e));
    }
  };

  const testConnection = async () => {
    setTesting(true);
    setFeedback("");
    try {
      await cadenceAPI.testDeepSeekConnection();
      setFeedback("连接成功");
    } catch (e) {
      setFeedback(`连接失败 · ${e instanceof Error ? e.message : String(e)}`);
    } finally {
      setTesting(false);
    }
  };

  const activeBoard =
    store.boards.find((b) => b.id === store.settingsBoardID) ??
    store.boards.find((b) => b.id === store.selectedBoardID) ??
    store.boards[0];

  const [pendingStages, setPendingStages] = useState<Stage[] | null>(null);
  const stages = pendingStages && pendingStages[0]?.boardID === activeBoard?.id
    ? pendingStages
    : store.data.stages.filter((st) => st.boardID === activeBoard?.id).sort((a, b) => a.order - b.order);
  const reorder = async (nextStages: Stage[]) => {
    if (!activeBoard || pendingStages) return;
    setPendingStages(nextStages);
    try {
      if (await store.reorderStages(activeBoard.id, nextStages)) store.showNotice("已更新阶段顺序");
    } finally {
      setPendingStages(null);
    }
  };

  const transport = activeTransportMode();

  return (
    <div className="flex-1 min-h-0 flex bg-[var(--bg-window)]">
      {/* Left Navigation */}
      <div className="w-[184px] shrink-0 border-r border-[var(--hairline)] bg-black/[0.015] dark:bg-white/[0.015] p-2.5 pt-3.5 flex flex-col gap-1">
        {PAGES.map((p) => (
          <SidebarNavRow
            key={p.id}
            icon={p.icon}
            title={p.title}
            selected={page === p.id}
            onClick={() => store.setSettingsPage(p.id)}
          />
        ))}
        <div className="flex-1" />
        <div className="text-center text-[11.5px] text-[var(--text-secondary)]/80 pb-1">
          Cadence {store.desktopInfo.version} (MyGo)
        </div>
      </div>

      {/* Right Scrollable Content */}
      <div className="flex-1 min-w-0 overflow-y-auto px-8 py-6">
        <div className="max-w-[660px] flex flex-col gap-5">
          <div>
            <h2 className="text-[20px] font-semibold">{pageMeta.title}</h2>
            <p className="text-[12.5px] text-[var(--text-secondary)] mt-1">{pageMeta.detail}</p>
          </div>

          {page === "general" && (
            <>
              <SectionCard title="外观模式">
                <div className="flex flex-col gap-2">
                  {APPEARANCE_MODES.map((m) => {
                    const selected = store.preferences.appearance === m.id;
                    return (
                      <button
                        key={m.id}
                        type="button"
                        onClick={() => void store.updatePreferences({ appearance: m.id })}
                        className={`flex items-center gap-3 rounded-[10px] px-3.5 py-2.5 text-left border cursor-pointer transition-all ${
                          selected
                            ? "bg-[var(--accent-soft)]/70 border-[var(--accent)]/75"
                            : "bg-black/[0.015] dark:bg-white/[0.02] border-[var(--hairline)] hover:bg-[var(--bg-surface-hover)]"
                        }`}
                      >
                        <span
                          className={`h-4 w-4 rounded-full border-[1.5px] flex items-center justify-center shrink-0 ${
                            selected ? "border-[var(--accent)]" : "border-[var(--text-secondary)]/45"
                          }`}
                        >
                          {selected && <span className="h-2 w-2 rounded-full bg-[var(--accent)]" />}
                        </span>
                        <div className="flex-1">
                          <div className="text-[13px] font-semibold">{m.title}</div>
                          <div className="text-[12px] text-[var(--text-secondary)]">{m.summary}</div>
                        </div>
                        <span className={selected ? "text-[var(--accent)]" : "text-[var(--text-secondary)]"}>
                          {m.icon}
                        </span>
                      </button>
                    );
                  })}
                </div>
              </SectionCard>

              <SectionCard title="启动与系统集成">
                <SettingRow title="启动默认视图" subtitle="打开 Cadence 时默认进入的工作区">
                  <BoardDropdown
                    width={144}
                    align="right"
                    trigger={
                      <DropdownChip
                        title={
                          store.preferences.defaultSection === "orders"
                            ? "订单管理"
                            : store.preferences.defaultSection === "products"
                            ? "产品档案"
                            : store.preferences.defaultSection === "boards"
                            ? "进度管理"
                            : "工作总览"
                        }
                      />
                    }
                  >
                    {(close) => (
                      <>
                        <PanelRow
                          title="工作总览"
                          selected={
                            store.preferences.defaultSection !== "products" &&
                            store.preferences.defaultSection !== "boards" &&
                            store.preferences.defaultSection !== "orders"
                          }
                          onClick={() => {
                            void store.updatePreferences({ defaultSection: "home" });
                            close();
                          }}
                        />
                        <PanelRow
                          title="产品档案"
                          selected={store.preferences.defaultSection === "products"}
                          onClick={() => {
                            void store.updatePreferences({ defaultSection: "products" });
                            close();
                          }}
                        />
                        <PanelRow
                          title="进度管理"
                          selected={store.preferences.defaultSection === "boards"}
                          onClick={() => {
                            void store.updatePreferences({ defaultSection: "boards" });
                            close();
                          }}
                        />
                        <PanelRow
                          title="订单管理"
                          selected={store.preferences.defaultSection === "orders"}
                          onClick={() => {
                            void store.updatePreferences({ defaultSection: "orders" });
                            close();
                          }}
                        />
                      </>
                    )}
                  </BoardDropdown>
                </SettingRow>

                <RowDivider />

                <SettingRow
                  title={
                    isMacPlatform(store.desktopInfo.os)
                      ? "全局快捷新建  ⌥⇧⌘N"
                      : "全局快捷新建  Ctrl+Shift+Alt+N"
                  }
                  subtitle={
                    !store.preferences.globalHotkeyEnabled
                      ? "已关闭"
                      : !store.desktopInfo.isDesktop
                      ? "仅桌面客户端支持全局快捷键"
                      : store.desktopInfo.hotkeyAvailable
                      ? "已启用，任意界面按下可新建卡片"
                      : "快捷键已被其他应用占用"
                  }
                  dot={
                    !store.preferences.globalHotkeyEnabled || !store.desktopInfo.isDesktop
                      ? "#9ca3af"
                      : store.desktopInfo.hotkeyAvailable
                      ? "#22c55e"
                      : "#f97316"
                  }
                >
                  <BoardSwitch
                    checked={store.preferences.globalHotkeyEnabled}
                    disabled={!store.desktopInfo.isDesktop}
                    onChange={(v) => void store.updatePreferences({ globalHotkeyEnabled: v })}
                  />
                </SettingRow>

                <RowDivider />

                <SettingRow
                  title="顶部菜单栏图标"
                  subtitle="在菜单栏查看临期提醒并快捷新建"
                >
                  <BoardSwitch
                    checked={store.preferences.showMenuBarExtra}
                    disabled={!store.desktopInfo.isDesktop}
                    onChange={(v) => void store.updatePreferences({ showMenuBarExtra: v })}
                  />
                </SettingRow>

                <RowDivider />

                <SettingRow title="开机自动启动" subtitle="登录系统时自动打开 Cadence">
                  <BoardSwitch
                    checked={store.desktopInfo.openAtLogin}
                    disabled={!store.desktopInfo.isDesktop}
                    onChange={async (v) => {
                      setLoginError(null);
                      try {
                        const actual = await desktopAPI.setOpenAtLogin(v);
                        store.setOpenAtLogin(actual);
                      } catch (e) {
                        setLoginError(e instanceof Error ? e.message : String(e));
                      }
                    }}
                  />
                </SettingRow>
                {loginError && (
                  <div className="pt-2 text-[12px] text-orange-500">{loginError}</div>
                )}
              </SectionCard>

              <SectionCard
                title="数据存储与线上同步"
                subtitle="默认读写本机 cadence.sqlite，也可接入远端服务实现多端同步"
              >
                <div className="flex flex-col gap-3">
                  <div className="flex items-center justify-between gap-2 text-[12.5px]">
                    <div className="flex items-center gap-2 min-w-0">
                      <Server className="h-4 w-4 text-[var(--text-secondary)] shrink-0" />
                      <span className="font-medium">当前模式</span>
                      <Badge tone={transport === "mygo-local" ? "blue" : "green"}>
                        {transport === "mygo-local"
                          ? "本机数据库"
                          : transport === "http-remote"
                          ? "线上同步"
                          : "网页模式"}
                      </Badge>
                    </div>
                  </div>
                  {(transport === "http-remote" ? getRemoteServerURL() : store.desktopInfo.dbPath) && (
                    <div className="text-[11.5px] font-mono text-[var(--text-secondary)] truncate selectable">
                      {transport === "http-remote" ? getRemoteServerURL() : store.desktopInfo.dbPath}
                    </div>
                  )}
                  <div className="flex flex-col gap-2">
                    <div className="flex items-center gap-2">
                      <DialogInput
                        value={serverInput}
                        onChange={(e) => setServerInput(e.target.value)}
                        placeholder="留空使用本机数据库，或填写服务端地址如 https://cadence.example.com"
                      />
                      <BoardButton
                        primary
                        size="sm"
                        disabled={connecting}
                        onClick={async () => {
                          setConnecting(true);
                          try {
                            await store.reconnectTransport(serverInput, tokenInput);
                          } finally {
                            setConnecting(false);
                          }
                        }}
                      >
                        {connecting ? "连接中…" : "应用"}
                      </BoardButton>
                      {getRemoteServerURL() && (
                        <BoardButton
                          size="sm"
                          disabled={connecting}
                          onClick={() => {
                            setServerInput("");
                            setTokenInput("");
                            void store.reconnectTransport("", "");
                          }}
                        >
                          切回本机
                        </BoardButton>
                      )}
                    </div>
                    {serverInput.trim() !== "" && (
                      <DialogInput
                        type="password"
                        value={tokenInput}
                        onChange={(e) => setTokenInput(e.target.value)}
                        placeholder="访问令牌 Token（若服务端配置了 --token）"
                      />
                    )}
                    {store.desktopInfo.isDesktop && store.desktopInfo.secretsSecured && (
                      <div className="text-[11.5px] text-[var(--text-secondary)]">
                        访问令牌与 DeepSeek API Key 均通过系统钥匙串加密保存
                      </div>
                    )}
                  </div>
                </div>
              </SectionCard>

              <SectionCard
                title="应用版本与更新"
                subtitle="支持 MyGo 签名一键自动更新，未配置签名公钥时自动检查 GitHub Releases"
              >
                <div className="flex flex-col gap-3">
                  <div className="flex items-center justify-between gap-2">
                    <div className="flex items-center gap-2 text-[12.5px]">
                      <span className="font-medium">当前版本</span>
                      <Badge tone="secondary">v{updateInfo?.currentVersion || store.desktopInfo.version}</Badge>
                      {updateInfo?.autoEnabled && <Badge tone="green">自动更新已就绪</Badge>}
                    </div>
                    <div className="flex items-center gap-2">
                      {updateInstalled ? (
                        <BoardButton primary size="sm" onClick={() => void desktopAPI.relaunchApp()}>
                          立即重启应用
                        </BoardButton>
                      ) : updateInfo?.available && updateInfo.canAutoInstall ? (
                        <BoardButton
                          primary
                          size="sm"
                          disabled={installingUpdate}
                          onClick={() => void handleInstallUpdate()}
                        >
                          <Download className="h-3.5 w-3.5" />
                          <span>
                            {installingUpdate
                              ? `下载安装中 ${updateProgress?.percent ?? 0}%…`
                              : `安装 v${updateInfo.latestVersion}`}
                          </span>
                        </BoardButton>
                      ) : updateInfo?.available && updateInfo.downloadURL ? (
                        <BoardButton
                          primary
                          size="sm"
                          onClick={() => void desktopAPI.openExternal(updateInfo.downloadURL!)}
                        >
                          <Download className="h-3.5 w-3.5" />
                          <span>前往下载 v{updateInfo.latestVersion}</span>
                        </BoardButton>
                      ) : null}
                      <BoardButton
                        size="sm"
                        disabled={checkingUpdate || installingUpdate}
                        onClick={() => void handleCheckUpdates()}
                      >
                        <RefreshCw className={`h-3.5 w-3.5 ${checkingUpdate ? "animate-spin" : ""}`} />
                        <span>{checkingUpdate ? "检查中…" : "检查更新"}</span>
                      </BoardButton>
                    </div>
                  </div>
                  {(updateErr || updateInfo?.message) && (
                    <div className={`text-[12px] ${updateErr ? "text-red-500" : "text-[var(--text-secondary)]"}`}>
                      {updateErr || updateInfo?.message}
                    </div>
                  )}
                  {updateInfo?.available && updateInfo.releaseNotes && (
                    <div className="rounded-[8px] bg-[var(--bg-surface-subtle)] px-3 py-2 text-[12px] text-[var(--text-secondary)] whitespace-pre-wrap max-h-[140px] overflow-y-auto selectable">
                      {updateInfo.releaseNotes}
                    </div>
                  )}
                </div>
              </SectionCard>
            </>
          )}

          {page === "ai" && (
            <>
              <SectionCard title="智能导入">
                <SettingRow
                  title="导入订单时默认使用 AI 解析"
                  subtitle="关闭或未配置 Key 时回退至本地列映射"
                >
                  <BoardSwitch
                    checked={store.preferences.aiImportEnabled}
                    onChange={(v) => void store.updatePreferences({ aiImportEnabled: v })}
                  />
                </SettingRow>
              </SectionCard>

              <SectionCard
                title="DeepSeek API"
                subtitle="AI 解析会将订单内容、指令及客户与品牌名录发送至以下服务"
              >
                <div className={testing ? "opacity-55 pointer-events-none" : ""}>
                  <SettingRow
                    title="API Key"
                    subtitle={keyStatus.status}
                    dot={keyStatus.source !== "none" ? "#22c55e" : "#f97316"}
                  >
                    <div className="w-[285px] flex flex-col items-end gap-2">
                      <div className="flex items-center gap-1.5 w-full">
                        <DialogInput
                          type={revealKey ? "text" : "password"}
                          value={customKey}
                          onChange={(e) => {
                            setCustomKey(e.target.value);
                            setFeedback("");
                          }}
                          placeholder="输入新 Key"
                        />
                        <BoardTooltip content={revealKey ? "隐藏 API Key" : "显示 API Key"}>
                          <button
                            type="button"
                            aria-label={revealKey ? "隐藏 API Key" : "显示 API Key"}
                            onClick={() => setRevealKey((v) => !v)}
                            className="h-7 w-7 flex items-center justify-center rounded-[6px] text-[var(--text-secondary)] hover:bg-[var(--bg-surface-hover)] cursor-pointer shrink-0"
                          >
                            {revealKey ? <EyeOff className="h-3.5 w-3.5" /> : <Eye className="h-3.5 w-3.5" />}
                          </button>
                        </BoardTooltip>
                      </div>
                      <div className="flex items-center gap-2">
                        <BoardButton
                          size="xs"
                          disabled={!customKey.trim()}
                          onClick={() => void saveKey(customKey)}
                        >
                          保存 Key
                        </BoardButton>
                        <BoardButton size="xs" onClick={() => void saveKey("")}>
                          清除自定义 Key
                        </BoardButton>
                      </div>
                    </div>
                  </SettingRow>

                  <RowDivider />

                  <SettingRow title="Base URL">
                    <DialogInput
                      value={baseURLDraft}
                      onChange={(e) => {
                        setFeedback("");
                        setBaseURLDraft(e.target.value);
                      }}
                      onBlur={commitBaseURL}
                      onKeyDown={(e) => {
                        if (e.key === "Enter" && !e.nativeEvent.isComposing) {
                          commitBaseURL();
                          e.currentTarget.blur();
                        }
                      }}
                      placeholder="https://api.deepseek.com"
                      className="!w-[285px]"
                    />
                  </SettingRow>

                  <RowDivider />

                  <SettingRow title="模型">
                    <div className="w-[285px] flex items-center gap-2">
                      <DialogInput
                        value={modelDraft}
                        onChange={(e) => {
                          setFeedback("");
                          setModelDraft(e.target.value);
                        }}
                        onBlur={commitModel}
                        onKeyDown={(e) => {
                          if (e.key === "Enter" && !e.nativeEvent.isComposing) {
                            commitModel();
                            e.currentTarget.blur();
                          }
                        }}
                        placeholder="deepseek-chat"
                      />
                      <BoardDropdown
                        width={196}
                        align="right"
                        trigger={<DropdownChip title="切换" width={72} />}
                      >
                        {(close) => (
                          <>
                            {["deepseek-chat", "deepseek-reasoner"].map((model) => (
                              <PanelRow
                                key={model}
                                title={model}
                                selected={modelDraft === model}
                                onClick={() => {
                                  setModelDraft(model);
                                  void store.updatePreferences({ deepSeekModel: model });
                                  close();
                                }}
                              />
                            ))}
                          </>
                        )}
                      </BoardDropdown>
                    </div>
                  </SettingRow>

                  <RowDivider />

                  <div className="flex items-center gap-3">
                    <BoardButton
                      size="sm"
                      disabled={testing || customKey !== ""}
                      onClick={() => void testConnection()}
                    >
                      {testing ? "测试中…" : "测试连接"}
                    </BoardButton>
                    <span className="text-[12px] text-[var(--text-secondary)]">
                      {feedback || (customKey ? "请先保存 Key" : "")}
                    </span>
                  </div>
                </div>
              </SectionCard>

              <SectionCard
                title="Agent / MCP 协议接入"
                subtitle="通过标准 MCP（stdio JSON-RPC 2.0）让 Antigravity、Codex、Claude 等直接读写本机或远端 Cadence（可选加 --read-only）"
              >
                <div className="flex flex-col gap-2.5">
                  <div className="flex items-center justify-between text-[12px] text-[var(--text-secondary)]">
                    <span className="inline-flex items-center gap-1.5">
                      <Terminal className="h-3.5 w-3.5" />
                      <span>客户端 MCP 配置片段</span>
                    </span>
                    <BoardButton
                      size="xs"
                      onClick={async () => {
                        try {
                          await navigator.clipboard.writeText(mcpSnippet);
                          store.showNotice("已复制 MCP 配置 JSON");
                        } catch {
                          store.showNotice("请手动选中复制");
                        }
                      }}
                    >
                      <Copy className="h-3 w-3" />
                      <span>复制配置</span>
                    </BoardButton>
                  </div>
                  <pre className="rounded-[9px] bg-[var(--bg-surface-subtle)] border border-[var(--hairline)] p-3 text-[11.5px] font-mono text-[var(--text-primary)] overflow-x-auto selectable">
                    {mcpSnippet}
                  </pre>
                </div>
              </SectionCard>
            </>
          )}

          {page === "boards" && activeBoard && (
            <>
              <SectionCard
                title="阶段管理"
                subtitle="管理各看板阶段，支持拖拽排序、新增、重命名与删除空阶段"
              >
                <div className="flex items-center justify-between gap-2">
                  <BoardDropdown
                    width={190}
                    trigger={<DropdownChip title={activeBoard.name} width={160} />}
                  >
                    {(close) => (
                      <>
                        {store.boards.map((b) => (
                          <PanelRow
                            key={b.id}
                            title={b.name}
                            selected={b.id === activeBoard.id}
                            onClick={() => {
                              store.setSettingsBoardID(b.id);
                              close();
                            }}
                          />
                        ))}
                      </>
                    )}
                  </BoardDropdown>
                  <BoardButton
                    primary
                    size="sm"
                    onClick={() =>
                      store.setNamingDialog({ kind: "stage", boardID: activeBoard.id, stage: null })
                    }
                  >
                    <Plus className="h-3.5 w-3.5" />
                    <span>添加阶段</span>
                  </BoardButton>
                </div>

                <SortableList items={stages} onReorder={reorder}>
                  {stages.map((stage, idx, arr) => {
                    const count = store.data.cards.filter((c) => c.stageID === stage.id).length;
                    const protectedDone = store.isOnlyDoneStage(stage);
                    return (
                      <React.Fragment key={stage.id}>
                        <RowDivider />
                        <SortableRow id={stage.id} label={stage.name} disabled={!!pendingStages}>
                          <span
                            className="h-[7px] w-[7px] rounded-full shrink-0"
                            style={{ background: stageColor(stage, idx) }}
                          />
                          <span className="text-[13px] font-medium truncate">{stage.name}</span>
                          {stage.done && <Badge tone="green">完成阶段</Badge>}
                          <div className="flex-1" />
                          <BoardTooltip content="含归档卡片">
                            <span
                              className="text-[12px] tabular-nums text-[var(--text-secondary)]"
                            >
                              {count} 张
                            </span>
                          </BoardTooltip>
                          <BoardTooltip content={protectedDone ? "至少保留一个完成阶段" : stage.done ? "取消完成" : "设为完成"}>
                            <BoardButton
                              size="xs"
                              disabled={!!pendingStages || protectedDone}
                              aria-description={protectedDone ? "至少保留一个完成阶段" : undefined}
                              onClick={() => void store.saveStage({ ...stage, done: !stage.done })}
                            >
                              {stage.done ? "取消完成" : "设为完成"}
                            </BoardButton>
                          </BoardTooltip>
                          <BoardButton
                            size="xs"
                            onClick={() =>
                              store.setNamingDialog({
                                kind: "stage",
                                boardID: activeBoard.id,
                                stage,
                              })
                            }
                          >
                            重命名
                          </BoardButton>
                          <BoardTooltip content={
                              protectedDone
                                ? "至少保留一个完成阶段"
                                : "仅可删除无卡片阶段，且至少保留一个阶段"
                            }>
                            <BoardButton
                              size="xs"
                              danger
                              disabled={!!pendingStages || protectedDone || count > 0 || arr.length <= 1}
                              onClick={() => void store.deleteStage(stage)}
                            >
                              删除
                            </BoardButton>
                          </BoardTooltip>
                        </SortableRow>
                      </React.Fragment>
                    );
                  })}
                </SortableList>
              </SectionCard>

              <SectionCard
                title="自动归档与归档库"
                subtitle="卡片进入完成阶段满指定天数后自动归档"
              >
                {store.boards.map((b, idx) => {
                  const active = store.data.cards.filter((c) => c.boardID === b.id && !c.archived).length;
                  const archived = store.data.cards.filter((c) => c.boardID === b.id && c.archived).length;
                  return (
                    <React.Fragment key={b.id}>
                      {idx > 0 && <RowDivider />}
                      <div className="flex items-center gap-2.5 min-h-[32px]">
                        <div className="min-w-0 flex-1">
                          <div className="text-[13px] font-medium truncate">{b.name}</div>
                          <div className="text-[12px] text-[var(--text-secondary)]">
                            活跃 {active} 张 · 已归档 {archived} 张
                          </div>
                        </div>
                        <BoardDropdown
                          width={144}
                          align="right"
                          trigger={<DropdownChip title={`${b.archiveDays} 天后`} />}
                        >
                          {(close) => (
                            <>
                              {ARCHIVE_PERIODS.map((days) => (
                                <PanelRow
                                  key={days}
                                  title={`${days} 天后`}
                                  selected={b.archiveDays === days}
                                  onClick={() => {
                                    void store.setArchiveDays(b.id, days);
                                    close();
                                  }}
                                />
                              ))}
                            </>
                          )}
                        </BoardDropdown>
                        <BoardButton
                          size="sm"
                          onClick={() => {
                            store.selectBoard(b);
                            store.setArchiveDialog({ query: "", client: "", brand: "", tag: "" });
                          }}
                        >
                          归档库
                        </BoardButton>
                      </div>
                    </React.Fragment>
                  );
                })}
              </SectionCard>
            </>
          )}

          {page === "notifications" && (
            <>
              <SectionCard title="交期系统通知">
                <SettingRow
                  title="启用交期到期通知"
                  subtitle="于设定日期 09:00 推送桌面通知"
                >
                  <BoardSwitch
                    checked={store.preferences.notificationsEnabled}
                    onChange={(v) => void store.updatePreferences({ notificationsEnabled: v })}
                  />
                </SettingRow>

                <RowDivider />

                <SettingRow
                  title="提前提醒时间"
                  subtitle="若已过提前提醒时间，将回退至到期当日 09:00"
                >
                  <BoardDropdown
                    width={144}
                    align="right"
                    disabled={!store.preferences.notificationsEnabled}
                    trigger={
                      <DropdownChip
                        title={
                          store.preferences.reminderLeadDays === 0
                            ? "到期当天"
                            : `提前 ${store.preferences.reminderLeadDays} 天`
                        }
                      />
                    }
                  >
                    {(close) => (
                      <>
                        {LEAD_OPTIONS.map((days) => (
                          <PanelRow
                            key={days}
                            title={days === 0 ? "到期当天" : `提前 ${days} 天`}
                            selected={store.preferences.reminderLeadDays === days}
                            onClick={() => {
                              void store.updatePreferences({ reminderLeadDays: days });
                              close();
                            }}
                          />
                        ))}
                      </>
                    )}
                  </BoardDropdown>
                </SettingRow>
              </SectionCard>

              <SectionCard title="菜单栏临期提醒">
                <SettingRow
                  title="临期显示范围"
                  subtitle="同步作用于首页与菜单栏，并始终包含已逾期事项"
                >
                  <BoardDropdown
                    width={144}
                    align="right"
                    trigger={<DropdownChip title={`${store.preferences.menuBarUpcomingDays} 天内`} />}
                  >
                    {(close) => (
                      <>
                        {UPCOMING_OPTIONS.map((days) => (
                          <PanelRow
                            key={days}
                            title={`${days} 天内`}
                            selected={store.preferences.menuBarUpcomingDays === days}
                            onClick={() => {
                              void store.updatePreferences({ menuBarUpcomingDays: days });
                              close();
                            }}
                          />
                        ))}
                      </>
                    )}
                  </BoardDropdown>
                </SettingRow>
              </SectionCard>
            </>
          )}
        </div>
      </div>
    </div>
  );
}

function SectionCard({
  title,
  subtitle,
  children,
}: {
  title: string;
  subtitle?: string;
  children: React.ReactNode;
}) {
  return (
    <div className="flex flex-col gap-2">
      <div>
        <div className="text-[13.5px] font-semibold">{title}</div>
        {subtitle && <div className="text-[12px] text-[var(--text-secondary)] mt-0.5">{subtitle}</div>}
      </div>
      <div
        style={{ boxShadow: "var(--shadow-panel)" }}
        className="rounded-[12px] bg-[var(--bg-surface)] border border-[var(--hairline)] px-4 py-3.5"
      >
        {children}
      </div>
    </div>
  );
}

function RowDivider() {
  return <div className="h-[1px] bg-[var(--hairline)] my-3" />;
}

function SettingRow({
  title,
  subtitle,
  dot,
  children,
}: {
  title: string;
  subtitle?: string;
  dot?: string;
  children: React.ReactNode;
}) {
  return (
    <div className="flex items-center justify-between gap-4 min-h-[28px]">
      <div className="min-w-0 flex-1">
        <div className="text-[13px] font-medium">{title}</div>
        {subtitle && (
          <div className="flex items-center gap-1.5 mt-0.5 text-[12px] text-[var(--text-secondary)]">
            {dot && <span className="h-1.5 w-1.5 rounded-full shrink-0" style={{ background: dot }} />}
            <span>{subtitle}</span>
          </div>
        )}
      </div>
      <div className="shrink-0">{children}</div>
    </div>
  );
}

function DropdownChip({ title, width = 120 }: { title: string; width?: number }) {
  return (
    <div
      style={{ width }}
      className="flex h-[28px] items-center justify-between gap-1.5 rounded-[7px] bg-[var(--bg-surface-subtle)] border border-[var(--hairline)] px-2.5 text-[12.5px] font-medium"
    >
      <span className="truncate">{title}</span>
      <DisclosureMark />
    </div>
  );
}
