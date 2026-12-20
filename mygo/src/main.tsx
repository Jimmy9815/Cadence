import React from "react";
import ReactDOM from "react-dom/client";
import "./index.css";
import { StoreProvider } from "./state/store";
import { AppShell } from "./views/AppShell";

ReactDOM.createRoot(document.getElementById("root")!).render(
  <React.StrictMode>
    <StoreProvider>
      <AppShell />
    </StoreProvider>
  </React.StrictMode>
);
