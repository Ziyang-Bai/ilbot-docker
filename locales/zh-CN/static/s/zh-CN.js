/*
 * Simplified Chinese UI overlay for ilbot.
 * Loaded after the original dynamic.js so ilbot can remain unmodified.
 */
(function () {
    "use strict";

    var exact = {
        "Conversation": "会话筛选",
        "Show All": "全部显示",
        "Hide All": "全部隐藏",
        "(hide this window)": "（隐藏此窗口）",
        "Shown nicks": "显示的昵称",
        "Hidden nicks": "隐藏的昵称",
        "Filtering Off": "关闭过滤",
        "Turn on filtering by nick": "启用昵称过滤",
        "Turn off filtering by nick": "关闭昵称过滤",
        "show": "显示",
        "hide": "隐藏",
        "Show/hide.": "展开/收起",
        "Enable summary mode": "启用摘要模式",
        "Save summary changes": "保存摘要更改",
        "show only summary lines": "仅显示摘要行",
        "disable summary mode": "关闭摘要模式",
        "show all lines": "显示所有行",
        "Loading...": "正在加载…",
        "Summary saved!": "摘要已保存！",
        "No changes to save": "没有需要保存的更改"
    };

    function translateText(text) {
        var trimmed = text.trim();
        if (exact[trimmed]) {
            return text.replace(trimmed, exact[trimmed]);
        }

        var m = trimmed.match(/^(\d+)\s+more elements\.$/);
        if (m) {
            return text.replace(trimmed, "另有 " + m[1] + " 个事件。");
        }

        if (trimmed === "(Spoken to:") {
            return text.replace(trimmed, "（提及：");
        }

        return text;
    }

    function translateTextNodes(root) {
        var walker = document.createTreeWalker(
            root,
            NodeFilter.SHOW_TEXT,
            null,
            false
        );
        var node;
        var nodes = [];
        while ((node = walker.nextNode())) {
            nodes.push(node);
        }
        nodes.forEach(function (n) {
            var translated = translateText(n.nodeValue);
            if (translated !== n.nodeValue) {
                n.nodeValue = translated;
            }
        });
    }

    function translateControls(root) {
        var buttons = root.querySelectorAll ?
            root.querySelectorAll('input[type="button"], input[type="submit"]') : [];

        Array.prototype.forEach.call(buttons, function (el) {
            if (el.value === "Look for new lines (r)") {
                el.value = "检查新消息（r）";
            }
        });
    }

    function translateCalendar(root) {
        var months = {
            Jan: "1月", Feb: "2月", Mar: "3月", Apr: "4月",
            May: "5月", Jun: "6月", Jul: "7月", Aug: "8月",
            Sep: "9月", Oct: "10月", Nov: "11月", Dec: "12月"
        };

        var titles = root.querySelectorAll ?
            root.querySelectorAll(".calendar_title th") : [];
        Array.prototype.forEach.call(titles, function (th) {
            var m = th.textContent.trim().match(
                /^(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+(\d{4})$/
            );
            if (m) {
                th.textContent = m[2] + "年" + months[m[1]];
            }
        });

        var dayNames = root.querySelectorAll ?
            root.querySelectorAll(".calendar .day_names") : [];
        Array.prototype.forEach.call(dayNames, function (row) {
            var labels = ["日", "一", "二", "三", "四", "五", "六"];
            var cells = row.querySelectorAll("th");
            Array.prototype.forEach.call(cells, function (th, i) {
                if (i < labels.length) {
                    th.textContent = labels[i];
                }
            });
        });
    }

    function localize(root) {
        root = root || document;
        translateTextNodes(root);
        translateControls(root);
        translateCalendar(root);
    }

    function start() {
        localize(document);

        var observer = new MutationObserver(function (mutations) {
            mutations.forEach(function (mutation) {
                Array.prototype.forEach.call(mutation.addedNodes, function (node) {
                    if (node.nodeType === 1) {
                        localize(node);
                    } else if (node.nodeType === 3 && node.parentNode) {
                        localize(node.parentNode);
                    }
                });
            });
        });

        observer.observe(document.body, {
            childList: true,
            subtree: true
        });
    }

    if (document.readyState === "loading") {
        document.addEventListener("DOMContentLoaded", start);
    } else {
        start();
    }
})();
