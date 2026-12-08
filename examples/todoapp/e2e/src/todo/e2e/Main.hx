package todo.e2e;

import genes.js.Async.await;
import js.Syntax;
import js.lib.Error;
import js.lib.Promise;
import js.lib.RegExp;
import todo.e2e.Playwright.PW;
import todo.e2e.PlaywrightTypes.ConsoleMessage;
import todo.e2e.PlaywrightTypes.Locator;
import todo.e2e.PlaywrightTypes.Page;
import todo.e2e.PlaywrightTypes.Request;
import todo.e2e.PlaywrightTypes.Route;

class Main {
  static function sleep(ms: Int): Promise<Void> {
    return cast Syntax.code("new Promise(resolve => setTimeout(resolve, {0}))",
      ms);
  }

  static function baseUrl(): String {
    return switch NodeGlobals.process().env.get("BASE_URL") {
      case null: "http://localhost:8787";
      case v: v;
    };
  }

  static function screenshotDir(): Null<String> {
    return switch NodeGlobals.process().env.get("TODOAPP_SCREENSHOT_DIR") {
      case null | "": null;
      case v: v;
    };
  }

  @:async
  static function waitForFontsReady(page: Page): Promise<Void> {
    final loadedFamilies: Array<String> = await(page.evaluate(() -> {
      return
        cast Syntax.code("document.fonts.ready.then(() => Array.from(document.fonts).filter(f => f.status === 'loaded').map(f => f.family.replace(/\"/g, '')))");
    }));
    for (family in ["Atelier Display", "Atelier Sans", "Atelier Mono"]) {
      if (loadedFamilies.indexOf(family) == -1)
        throw 'Expected self-hosted font "$family" to be loaded; loaded='
          + loadedFamilies.join(", ");
    }
  }

  @:async
  static function activeElementId(page: Page): Promise<String> {
    return await(page.evaluate(() -> {
      return
        cast Syntax.code("(document.activeElement && document.activeElement.id) || ''");
    }));
  }

  @:async
  static function blurActiveElement(page: Page): Promise<Void> {
    await(page.evaluate(() -> {
      return
        cast Syntax.code("(() => { if (document.activeElement instanceof HTMLElement) document.activeElement.blur(); })()");
    }));
  }

  @:async
  static function waitForChecked(locator: Locator,
      timeoutMs: Int): Promise<Void> {
    final start = haxe.Timer.stamp();
    while (true) {
      final checked = await(locator.isChecked());
      if (checked)
        return;
      if ((haxe.Timer.stamp() - start) * 1000 > timeoutMs)
        throw "Expected todo checkbox to be checked";
      await(sleep(50));
    }
  }

  @:async
  static function waitForCount(locator: Locator, expected: Int,
      timeoutMs: Int): Promise<Void> {
    final start = haxe.Timer.stamp();
    while (true) {
      final count = await(locator.count());
      if (count == expected)
        return;
      if ((haxe.Timer.stamp() - start) * 1000 > timeoutMs)
        throw 'Expected count $expected, got $count';
      await(sleep(50));
    }
  }

  @:async
  static function waitForActiveElementId(page: Page, expectedId: String,
      timeoutMs: Int): Promise<Void> {
    final start = haxe.Timer.stamp();
    while (true) {
      final current = await(activeElementId(page));
      if (current == expectedId)
        return;
      if ((haxe.Timer.stamp() - start) * 1000 > timeoutMs)
        throw 'Expected activeElement #$expectedId, got #$current';
      await(sleep(50));
    }
  }

  @:async
  static function waitForPaintSettle(page: Page): Promise<Void> {
    await(page.evaluate(() -> {
      return
        cast Syntax.code("new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))");
    }));
  }

  @:async
  static function captureShot(page: Page, fileName: String,
      maskDynamic: Bool): Promise<Void> {
    final dir = screenshotDir();
    if (dir == null)
      return;
    await(waitForFontsReady(page));
    await(blurActiveElement(page));
    await(waitForPaintSettle(page));
    await(sleep(120));
    final targetPath = dir + "/" + fileName;
    if (maskDynamic) {
      await(page.screenshot({
        path: targetPath,
        fullPage: false,
        animations: "disabled",
        mask: [page.locator('[data-screenshot-dynamic="true"]')],
        maskColor: "#e8dfcf"
      }));
    } else {
      await(page.screenshot({
        path: targetPath,
        fullPage: false,
        animations: "disabled"
      }));
    }
  }

  static function main() {
    PW.testPage("todoapp: self-hosted assets, landmarks, and visual baselines (desktop + mobile)",
      @:async
      function(page: Page): Promise<Void> {
        final url = baseUrl();
        final externalUrls: Array<String> = [];
        final pageErrors: Array<String> = [];

        page.on("request", (req: Request) -> {
          final reqUrl = req.url();
          if (!StringTools.startsWith(reqUrl, url)
            && !StringTools.startsWith(reqUrl, "data:"))
            externalUrls.push(reqUrl);
        });
        page.on("pageerror", (err: Error) -> {
          pageErrors.push(err.message);
        });

        await(page.setViewportSize({width: 1280, height: 840}));
        await(page.goto(url + "/"));
        await(page.getByText("Your ledger is clear").waitFor());
        await(page.getByText("interop: ts-imports-haxe-ok").waitFor());
        await(waitForFontsReady(page));

        // Semantic landmarks + skip-to-content link.
        await(waitForCount(page.locator("header.ledger-masthead"), 1, 5000));
        await(waitForCount(page.locator("main#main-content"), 1, 5000));
        await(waitForCount(page.locator("footer.ledger-footer"), 1, 5000));
        await(waitForCount(page.locator("a.skip-link"), 1, 5000));

        await(captureShot(page, "desktop-empty.png", false));

        // Seed two deterministic tasks and check off the second one so the
        // progress ring (50%), badges, and filter tallies render visibly.
        await(page.getByPlaceholder("New todo")
          .fill("Draft compiler design note"));
        await(page.getByRole("button", {name: "Add"}).click());
        await(waitForCount(page.getByRole("link", {
          name: "Draft compiler design note"
        }), 1, 5000));

        await(page.getByPlaceholder("New todo")
          .fill("Review TSX visual parity"));
        await(page.getByRole("button", {name: "Add"}).click());
        await(waitForCount(page.getByRole("link", {
          name: "Review TSX visual parity"
        }), 1, 5000));

        await(page.locator('input[type="checkbox"]').nth(1).click());
        await(waitForChecked(page.locator('input[type="checkbox"]').nth(1),
          5000));
        await(page.getByText("50%").waitFor());
        await(page.getByRole("button", {name: "Dismiss"}).click());
        await(waitForCount(page.locator(".ledger-banner"), 0, 5000));

        await(captureShot(page, "desktop-ledger.png", false));

        await(page.setViewportSize({width: 390, height: 844}));
        await(captureShot(page, "mobile-ledger.png", false));

        await(page.setViewportSize({width: 1280, height: 840}));
        await(page.getByRole("link", {name: "Draft compiler design note"})
          .click());
        await(page.waitForURL(new RegExp("/todos/"), {waitUntil: "commit"}));
        await(page.getByText("Task Details").waitFor());
        await(captureShot(page, "desktop-detail.png", true));

        // Clean up seeded tasks so subsequent journeys begin with an empty store.
        await(page.getByRole("link", {name: "Back"}).click());
        await(page.waitForURL(url + "/", {waitUntil: "commit"}));
        await(waitForCount(page.getByRole("button", {name: "Delete"}), 2,
          5000));
        await(page.getByRole("button", {name: "Delete"}).nth(0).click());
        await(waitForCount(page.getByRole("button", {name: "Delete"}), 1,
          5000));
        await(page.getByRole("button", {name: "Delete"}).nth(0).click());
        await(page.getByText("Your ledger is clear").waitFor());

        if (externalUrls.length > 0)
          throw "Detected network-dependent visual/asset requests: "
            + externalUrls.join(", ");
        if (pageErrors.length > 0)
          throw "Detected uncaught page errors: " + pageErrors.join("; ");
      });

    PW.testPage("todoapp: filters, search, reset, and workspace density context",
      @:async
      function(page: Page): Promise<Void> {
        final url = baseUrl();

        await(page.goto(url + "/"));
        await(page.getByText("Your ledger is clear").waitFor());

        // Workspace Context + useReducer density toggle.
        final shell = page.locator(".ledger-shell");
        final initialDensity = await(shell.getAttribute("data-density"));
        if (initialDensity != "comfortable")
          throw 'Expected initial density "comfortable", got $initialDensity';
        await(page.getByRole("button", {name: "Density"}).click());
        final compactDensity = await(shell.getAttribute("data-density"));
        if (compactDensity != "compact")
          throw 'Expected toggled density "compact", got $compactDensity';
        await(page.getByRole("button", {name: "Density"}).click());

        // The QA runner gives each profile a fresh empty store. These two
        // records make the expected filter result independent of production
        // filtering code: one remains open and one is explicitly completed.
        await(page.getByPlaceholder("New todo").fill("Filter open"));
        await(page.getByRole("button", {name: "Add"}).click());
        await(waitForCount(page.getByRole("link", {name: "Filter open"}), 1,
          5000));

        await(page.getByPlaceholder("New todo").fill("Filter done"));
        await(page.getByRole("button", {name: "Add"}).click());
        await(waitForCount(page.getByRole("link", {name: "Filter done"}), 1,
          5000));

        await(page.locator('input[type="checkbox"]').nth(1).click());
        await(waitForChecked(page.locator('input[type="checkbox"]').nth(1),
          5000));

        // Manually authored filter truth table (exercises generic ChoiceGroup + TodoFilter).
        await(page.getByRole("button", {name: "All todos"}).click());
        await(waitForCount(page.getByRole("link", {name: "Filter open"}), 1,
          5000));
        await(waitForCount(page.getByRole("link", {name: "Filter done"}), 1,
          5000));

        await(page.getByRole("button", {name: "Open todos"}).click());
        await(waitForCount(page.getByRole("link", {name: "Filter open"}), 1,
          5000));
        await(waitForCount(page.getByRole("link", {name: "Filter done"}), 0,
          5000));

        await(page.getByRole("button", {name: "Completed todos"}).click());
        await(waitForCount(page.getByRole("link", {name: "Filter open"}), 0,
          5000));
        await(waitForCount(page.getByRole("link", {name: "Filter done"}), 1,
          5000));

        // Inline search empty-filter state + Reset filters action.
        await(page.getByPlaceholder("Search titles...").fill("no-match-xyz"));
        await(page.getByText("No matching tasks").waitFor());
        await(page.getByRole("button", {name: "Reset filters"}).click());
        await(waitForCount(page.getByRole("link", {name: "Filter open"}), 1,
          5000));
        await(waitForCount(page.getByRole("link", {name: "Filter done"}), 1,
          5000));

        await(page.getByRole("button", {name: "Delete"}).nth(0).click());
        await(waitForCount(page.getByRole("link", {name: "Filter open"}), 0,
          5000));
        await(page.getByRole("button", {name: "Delete"}).nth(0).click());
        await(waitForCount(page.getByRole("link", {name: "Filter done"}), 0,
          5000));
      });

    PW.testPage("todoapp: validation, refs, keyboard shortcuts, form submit, detail save, delete",
      @:async
      function(page: Page): Promise<Void> {
        final nodeConsole = NodeGlobals.console();
        final url = baseUrl();

        page.on("pageerror", (err: Error) -> {
          nodeConsole.error("[pageerror]", err);
        });
        page.on("console", (msg: ConsoleMessage) -> {
          nodeConsole.log("[console]", msg.type(), msg.text());
        });

        await(page.goto(url + "/"));
        await(page.getByText("interop: ts-imports-haxe-ok").waitFor());

        // Blank submit displays error banner without a misleading Retry action and focuses composer via useRef.
        await(page.getByRole("button", {name: "Add"}).click());
        await(page.getByText("Title is required").waitFor());
        await(waitForCount(page.getByRole("button", {name: "Retry"}), 0, 5000));
        await(waitForActiveElementId(page, "new-todo-input", 5000));
        await(page.getByRole("button", {name: "Dismiss"}).click());
        await(waitForCount(page.getByText("Title is required"), 0, 5000));

        // Mutation errors omit Retry (reloading the list would not retry the failed write).
        await(page.route("**/api/todos", (route: Route) -> {
          return if (route.request().method() == "POST") {
            route.fulfill({
              status: 500,
              contentType: "application/json",
              body: '{"error":"write failed"}'
            });
          } else {
            route.fallback();
          };
        }));
        await(page.getByPlaceholder("New todo").fill("Failed write"));
        await(page.getByRole("button", {name: "Add"}).click());
        await(page.getByText("Failed to create todo").waitFor());
        await(waitForCount(page.getByRole("button", {name: "Retry"}), 0, 5000));
        await(page.unroute("**/api/todos"));
        await(page.getByRole("button", {name: "Dismiss"}).click());
        await(page.getByPlaceholder("New todo").fill(""));

        // Initial load failure renders a dedicated error state rather than an empty ledger, and Retry reloads cleanly.
        await(page.route("**/api/todos", (route: Route) -> {
          return if (route.request().method() == "GET") {
            route.fulfill({
              status: 500,
              contentType: "application/json",
              body: '{"error":"load failed"}'
            });
          } else {
            route.fallback();
          };
        }));
        await(page.goto(url + "/"));
        await(page.getByText("Failed to load todos").waitFor());
        await(page.getByText("Unable to load ledger").waitFor());
        await(waitForCount(page.getByText("Your ledger is clear"), 0, 5000));
        await(page.unroute("**/api/todos"));
        await(page.getByRole("button", {name: "Retry"}).click());
        await(page.getByText("Your ledger is clear").waitFor());

        // Keyboard shortcut `/` focuses composer, `Escape` clears draft, `Enter` submits form.
        await(blurActiveElement(page));
        await(page.keyboard.press("/"));
        await(waitForActiveElementId(page, "new-todo-input", 5000));
        await(page.keyboard.type("Temporary draft"));
        await(page.keyboard.press("Escape"));
        final cleared = await(page.locator("#new-todo-input").inputValue());
        if (cleared != "")
          throw 'Expected Escape to clear composer input, got "$cleared"';

        await(page.keyboard.type("Buy milk"));
        await(page.keyboard.press("Enter"));
        await(waitForCount(page.getByRole("link", {name: "Buy milk"}), 1,
          5000));
        await(page.getByText('Added "Buy milk"').waitFor());

        await(page.getByRole("link", {name: "Buy milk"}).click());
        await(page.waitForURL(new RegExp("/todos/"), {waitUntil: "commit"}));
        final detailUrl = page.url();
        if (detailUrl.indexOf("/todos/") == -1)
          throw 'Expected /todos/:id URL, got ' + detailUrl;

        await(page.getByRole("textbox", {name: "Title"}).fill("Buy oat milk"));
        await(page.getByRole("button", {name: "Save"}).click());
        await(page.waitForURL(url + "/", {waitUntil: "commit"}));

        await(page.getByText('Saved "Buy oat milk"').waitFor());
        await(page.getByRole("link", {name: "Buy oat milk"}).waitFor());
        final count = await(page.getByRole("link", {name: "Buy oat milk"})
          .count());
        if (count != 1)
          throw 'Expected updated todo title in list, got $count';

        await(page.locator('input[type="checkbox"]').nth(0).click());
        await(waitForChecked(page.locator('input[type="checkbox"]').nth(0),
          5000));
        await(page.getByRole("button", {name: "Delete"}).nth(0).click());
        await(waitForCount(page.getByRole("link", {name: "Buy oat milk"}), 0,
          5000));
      });

    PW.testPage("todoapp: deep-link refresh, detail status toggle, and detail delete",
      @:async
      function(page: Page): Promise<Void> {
        final url = baseUrl();

        await(page.goto(url + "/"));
        await(page.getByPlaceholder("New todo").fill("Deep link todo"));
        await(page.getByRole("button", {name: "Add"}).click());
        await(page.getByRole("link", {name: "Deep link todo"}).waitFor());
        await(page.getByRole("link", {name: "Deep link todo"}).click());
        await(page.waitForURL(new RegExp("/todos/"), {waitUntil: "commit"}));

        final detailUrl = page.url();
        if (detailUrl.indexOf("/todos/") == -1)
          throw 'Expected /todos/:id URL, got ' + detailUrl;

        // Refresh by navigating directly to the same URL again.
        await(page.goto(detailUrl));
        final value = await(page.locator("#detail-title-input").inputValue());
        if (value != "Deep link todo")
          throw 'Expected detail title to persist after deep-link refresh, got '
            + value;

        // Toggle completion directly on the detail route, then delete via PrettyButton danger variant.
        await(page.getByRole("button", {name: "Mark completed"}).click());
        await(page.getByRole("button", {name: "Mark open"}).waitFor());
        await(page.getByRole("button", {name: "Delete"}).click());
        await(page.waitForURL(url + "/", {waitUntil: "commit"}));
        await(waitForCount(page.getByRole("link", {name: "Deep link todo"}),
          0, 5000));
      });

    PW.testPage("todoapp: invalid deep link shows error and can return home",
      @:async
      function(page: Page): Promise<Void> {
        final url = baseUrl();

        await(page.goto(url + "/todos/does-not-exist"));
        await(page.getByText("Todo not found").waitFor());
        await(page.getByRole("link", {name: "Back"}).click());
        await(page.waitForURL(url + "/", {waitUntil: "commit"}));
        await(page.getByText("Atelier Tasks").waitFor());
      });
  }
}
