/**
 * AudioIn: the "Audio In" item on the Material Skin home page.
 * Loaded by the custom.js that the AudioIn plugin sets up. A click opens the plugin page in
 * Material's iframe dialog (same path as Extras items: dlg.open "iframe").
 * Everything is in one function, so it does not touch global names of other scripts.
 */
(function () {
    'use strict';

    var AUDIOIN_PAGE = "/plugins/AudioIn/index.html";
    var AUDIOIN_TITLE = "Audio In";
    var WAIT_MS = 200;
    var WAIT_LIMIT = 300;

    function globalType(name) {
        try {
            return (0, eval)("typeof " + name);
        } catch (e) {
            return "undefined";
        }
    }

    function missingGlobals() {
        return ["bus", "app", "TOP_ID_PREFIX"].filter(function (name) { return "undefined" == globalType(name); });
    }

    function itemId() {
        return TOP_ID_PREFIX + "audioin";
    }

    // Material opens "extra" items in an iframe dialog: bus.$emit("dlg.open", "iframe", url + "player=<id>", title, ...)
    function topItem() {
        return { id: itemId(), title: AUDIOIN_TITLE, icon: "graphic_eq", type: "extra", url: AUDIOIN_PAGE + "?", weight: 97 };
    }

    function showOnHome(view) {
        if (!view.top.some(function (i) { return i.id == itemId(); })) {
            view.top.push(topItem());
        }
        if (view.isTop && view.history.length < 1) {
            view.items = view.topExtra && view.$store.state.detailedHomeItems.length > 0 && view.grid.use ? view.topExtra.concat(view.top) : view.top;
            view.layoutGrid(true);
        }
    }

    // Our item is not saved into the user's home page list.
    function patchView(view) {
        if (view.audioinPatched) {
            return;
        }
        view.audioinPatched = true;
        var originalSave = view.saveTopList;
        view.saveTopList = function () {
            var all = view.top;
            view.top = all.filter(function (i) { return i.id != itemId(); });
            originalSave.call(view);
            view.top = all;
        };
    }

    function attach(view) {
        patchView(view);
        showOnHome(view);
    }

    function findBrowseView(vm) {
        if (vm.initItems && vm.top) {
            return vm;
        }
        for (var i = 0; i < vm.$children.length; ++i) {
            var found = findBrowseView(vm.$children[i]);
            if (found) {
                return found;
            }
        }
        return undefined;
    }

    // For other scripts and the console: opens the page directly.
    window.audioinOpen = function () {
        bus.$emit("dlg.open", "iframe", AUDIOIN_PAGE, AUDIOIN_TITLE);
    };

    function safeAttach(view) {
        try {
            attach(view);
        } catch (e) {
            console.warn("AudioIn: could not add the Audio CD item", e);
        }
    }

    function install() {
        if (window.audioinMaterialInstalled) {
            return;
        }
        window.audioinMaterialInstalled = true;
        // Live input: no duration, so Material shows only the elapsed time, small and alone; make it a big clock
        // (only while the player plays Audio In, radio streams stay as they are)
        var css = document.createElement("style");
        // (while paused the stream reports a long length so LMS keeps it: the bar and that length stay hidden)
        css.textContent = "body.audioin-live .np-time-layout{height:auto!important}"
            + "body.audioin-live .np-time-layout .np-pos{font-size:2.4em;line-height:1.2em;height:auto;margin:0.1em 0 0.35em;"
            + "text-align:center!important;width:100%}"
            + "body.audioin-live .np-time-layout #pos-slider,body.audioin-live .np-time-layout .np-duration{display:none!important}"
            // only Pause does something for a live input: repeat, shuffle, previous and next are hidden (the space
            // stays, so Pause keeps its place in the middle)
            + "body.audioin-live .np-playback .np-std-button,body.audioin-live .np-playback .np-skip,"
            + "body.audioin-live .np-controls .np-std-button,body.audioin-live .np-controls .np-skip{visibility:hidden!important}";
        document.head.appendChild(css);
        bus.$on("playerStatus", function (st) {
            var c = st && st.current ? st.current : {};
            var live = /\/plugins\/AudioIn\//.test(c.artwork_url || "") || /^audioin:/.test(c.url || "");
            document.body.classList.toggle("audioin-live", live);
        });
        bus.$on("homeScreenItems", function (view) {
            if (view.initItems && view.top) {
                safeAttach(view);
            }
        });
        var view;
        try {
            view = findBrowseView(app);
        } catch (e) {
            console.warn("AudioIn: Material view not found", e);
        }
        if (view) {
            safeAttach(view);
        }
    }

    function waitForMaterial(attempt) {
        var missing = missingGlobals();
        if (0 == missing.length) {
            install();
        } else if (attempt < WAIT_LIMIT) {
            setTimeout(function () { waitForMaterial(attempt + 1); }, WAIT_MS);
        } else {
            console.warn("AudioIn: Material Skin changed, the Audio CD item is disabled. Missing: " + missing.join(", "));
        }
    }

    waitForMaterial(0);
})();
