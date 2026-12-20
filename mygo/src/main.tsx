import React from "react";
import ReactDOM from "react-dom/client";
import "./index.css";
import { StoreProvider } from "./state/store";
import { AppShell } from "./views/AppShell";

class AppErrorBoundary extends React.Component<
  { children: React.ReactNode },
  { error: Error | null }
> {
  state: { error: Error | null } = { error: null };

  static getDerivedStateFromError(error: Error) {
    return { error };
  }

  render() {
    if (this.state.error) {
      return (
        <div className="h-full w-full flex items-center justify-center bg-[var(--bg-window)] text-[var(--text-primary)] p-6">
          <div
            style={{ boxShadow: "var(--shadow-dialog)" }}
            className="w-full max-w-[420px] rounded-[14px] bg-[var(--bg-panel)] border border-[var(--hairline-strong)] p-6 flex flex-col gap-3"
          >
            <h2 className="text-[16px] font-semibold">界面发生意外错误</h2>
            <p className="text-[12.5px] text-[var(--text-secondary)] leading-relaxed break-words">
              {this.state.error.message || "未知渲染异常"}
            </p>
            <div className="flex justify-end gap-2 pt-1">
              <button
                type="button"
                onClick={() => this.setState({ error: null })}
                className="h-[30px] px-3 rounded-[7px] bg-[var(--bg-surface-subtle)] hover:bg-[var(--bg-surface-hover)] text-[12.5px] font-medium cursor-pointer"
              >
                重试渲染
              </button>
              <button
                type="button"
                onClick={() => window.location.reload()}
                className="h-[30px] px-3 rounded-[7px] bg-[var(--accent)] text-white text-[12.5px] font-medium cursor-pointer"
              >
                重新加载
              </button>
            </div>
          </div>
        </div>
      );
    }
    return this.props.children;
  }
}

ReactDOM.createRoot(document.getElementById("root")!).render(
  <React.StrictMode>
    <AppErrorBoundary>
      <StoreProvider>
        <AppShell />
      </StoreProvider>
    </AppErrorBoundary>
  </React.StrictMode>
);
