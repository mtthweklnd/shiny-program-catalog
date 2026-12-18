// www/app.js
// Lightweight client-side bridge for Bootstrap 5 offcanvas, sortable table, KPI strip, and Manage Lists actions.

(function () {
  "use strict";

  // 1. Bootstrap 5 Offcanvas Drawer open/close via Shiny custom message
  Shiny.addCustomMessageHandler("apc-offcanvas", function (msg) {
    var el = document.getElementById(msg.id || "program_detail_offcanvas");
    if (!el || typeof bootstrap === "undefined") return;
    var instance = bootstrap.Offcanvas.getOrCreateInstance(el);
    if (msg.action === "show") {
      instance.show();
    } else if (msg.action === "hide") {
      instance.hide();
    }
  });

  // Notify Shiny when the offcanvas finishes hiding (ESC, backdrop, or close button)
  document.addEventListener("hidden.bs.offcanvas", function (evt) {
    if (evt.target && evt.target.id === "program_detail_offcanvas") {
      Shiny.setInputValue("drawer_hidden_event", Date.now(), { priority: "event" });
    }
  });

  // 2. Delegated click handler for interactive elements
  document.addEventListener("click", function (evt) {
    // Program table row selection
    var row = evt.target.closest("tr.apc-row-selectable");
    if (row && row.dataset.programId) {
      var inputId = row.dataset.inputId || "programs-row_clicked";
      Shiny.setInputValue(
        inputId,
        { program_id: parseInt(row.dataset.programId, 10), nonce: Date.now() },
        { priority: "event" }
      );
      return;
    }

    // Sortable column header
    var th = evt.target.closest("th.apc-sortable-th");
    if (th && th.dataset.sortCol) {
      var sortInputId = th.dataset.inputId || "programs-sort_clicked";
      Shiny.setInputValue(
        sortInputId,
        { col: th.dataset.sortCol, nonce: Date.now() },
        { priority: "event" }
      );
      return;
    }

    // Clickable KPI summary card
    var kpi = evt.target.closest(".apc-kpi-card");
    if (kpi && kpi.dataset.kpiKey) {
      var kpiInputId = kpi.dataset.inputId || "programs-kpi_clicked";
      Shiny.setInputValue(
        kpiInputId,
        { key: kpi.dataset.kpiKey, nonce: Date.now() },
        { priority: "event" }
      );
      return;
    }

    // Copy immutable ProgramId UID to clipboard
    var copyBtn = evt.target.closest(".apc-copy-uid");
    if (copyBtn && copyBtn.dataset.uid) {
      evt.stopPropagation();
      var uid = copyBtn.dataset.uid;
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(uid).then(function () {
          copyBtn.classList.add("is-copied");
          copyBtn.setAttribute("title", "Copied!");
          setTimeout(function () {
            copyBtn.classList.remove("is-copied");
            copyBtn.setAttribute("title", "Copy Program ID");
          }, 1500);
        });
      }
      return;
    }

    // Manage Lists row action buttons (edit, archive, restore, delete)
    var actionBtn = evt.target.closest(".apc-list-action-btn");
    if (actionBtn && !actionBtn.disabled) {
      var actionInputId = actionBtn.dataset.inputId || "manage_lists-item_action";
      Shiny.setInputValue(
        actionInputId,
        {
          action: actionBtn.dataset.action,
          id: parseInt(actionBtn.dataset.itemId, 10),
          list_key: actionBtn.dataset.listKey,
          nonce: Date.now()
        },
        { priority: "event" }
      );
    }
  });
})();
