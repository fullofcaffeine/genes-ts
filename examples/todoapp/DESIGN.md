# Atelier Tasks — Visual Direction and HXX/TSX Architecture

## Visual Direction

Todoapp follows an **Atelier Ledger** visual direction inspired by tactile archival print stationery and Swiss architectural notebooks:

- **Color tokens (`web/assets/app.css`)**: Warm archival paper canvas (`#F5EFE4`) with subtle dot-grid texture, elevated cream sheets (`#FFFDF8`), warm hairline rules (`#DDD2BE`), deep espresso ink (`#1D1916`, >13:1 contrast), vermilion print-stamp primary accent (`#B83B22`), sage completion accent (`#235843`), and crimson error ink (`#9F2222`).
- **Self-hosted typography (`web/assets/fonts/`)**: Three SIL OFL 1.1 webfont families served locally by the Express backend with zero external network calls — **Newsreader 600** (editorial serif display headings), **Assistant 400/600/700** (UI copy and controls), and **Cascadia Code 400** (counters, filter tallies, keyboard badges, and task metadata).
- **Custom visual assets**: Inline SVG Atelier Ledger emblem (`App.hx`), live SVG completion progress ring (`ProgressGauge.hx` using `strokeDasharray` / `strokeDashoffset`), and local SVG favicon (`web/assets/favicon.svg`).
- **Responsive layout & states**: Verified across desktop (`1280×840`) and mobile (`390×844`) viewports with explicit loading (`aria-busy`), empty-ledger, empty-filter, error (`role="alert"` with Retry/Dismiss), and success confirmation (`role="status" aria-live="polite"`) states.
- **Accessibility & motion**: Semantic landmarks (`header`, `nav`, `main`, `section`, `form`, `footer`), skip-to-content link, keyboard shortcuts (`/` to focus composer, `Escape` to clear input/search/banners, `Enter` to submit forms), high-contrast `:focus-visible` outlines, and `@media (prefers-reduced-motion: reduce)` compliance.

## HXX / TSX Feature Ownership

One Haxe source tree under `examples/todoapp/src/todo/web/` compiles identically to source TSX (`build.hxml`), low-level `createElement` TypeScript (`build.lowlevel.hxml`), minimal runtime TSX (`build.minimal.hxml`), and direct classic ESM JavaScript + `.d.ts` (`build.classic.hxml`):

- **Intrinsic tags & SVG props**: Semantic HTML elements plus `<svg>` / `<circle>` / `<path>` / `<rect>` with `strokeDasharray` and `strokeDashoffset`.
- **Typed Haxe & authored TSX components**: Module-level `@:genes.reactComponent` functions (`WorkspaceProvider`, `LedgerBadge`, `ProgressGauge`, `StatusBanner`, `TodoItemRow`), generic `ChoiceGroup.View<T>`, React Router 8 externs, and authored TSX `PrettyButton.tsx`.
- **Fragments, safe spreads, & source-preserving child inlining**: `jsx('<>...</>')` fragments, typed `{...attrs}` spreads on intrinsic `<input>` and typed `<LedgerBadge>`, and pure nested HXX trees that inline directly into idiomatic TSX without compiler carrier noise.
- **Contextual generic callbacks & events**: Generic `<ChoiceGroup.View>` infers item types into `getKey`, `getLabel`, `getCount`, and `onSelect`; DOM handlers (`onSubmit`, `onChange`, `onKeyDown`) receive concrete `genes.react` event types alongside custom component callbacks.
- **Hooks, refs, & context**: `useState`, `useStateLazy`, `useReducer`, `useEffect` (with `Void->Void` cleanup), `useMemo` (with dependency snapshots), `useCallback`, `useRef` (attached to `<input ref={...}>`), `createContext`, `<WorkspaceContext.Provider>`, and `useContext`.

## Visual Verification & Determinism

Playwright runs the same functional and visual journeys against both the `ts` and `classic` profiles (`yarn test:examples --playwright`):

- Self-hosted fonts use `font-display: block` and tests await `document.fonts.ready` before capturing screenshots.
- Reduced motion is enforced (`reducedMotion: "reduce"`, `animations: "disabled"`), and dynamic task IDs/timestamps on `/todos/:id` are masked via `[data-screenshot-dynamic="true"]`.
- Reviewed viewport baselines live under `examples/todoapp/e2e/visual-baselines/`; in addition, `ts` and `classic` screenshots captured on the same runner must be visually equivalent pixel-for-pixel.
