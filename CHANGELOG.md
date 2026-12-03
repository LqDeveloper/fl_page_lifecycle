# Changelog

## 0.0.6

Android-style page lifecycle for Flutter. Register `FlRouteObserver()` in
`navigatorObservers`, mix `FlPageLifecycleMixin` into a `State`, and override the callbacks
you need.

- `FlPageLifecycleMixin` — `onPageStart` / `onPageResume` / `onPagePause` / `onPageStop`,
  paired and idempotent, plus first frame, route transition animations and app
  foreground/background. A popup or non-opaque route on top only pauses the page.
- `FlPageIndexScope` — the same events for children of `PageView`, `TabBarView` and
  `IndexedStack`, driven by page index, with an optional path and name per page. Those passed
  to `wrapChildren` / `wrapItemBuilder` are known for the whole container, so page changes
  report the right page even when it has not been built yet (`jumpToPage`, tab switches
  without animation).
- `FlPageTracker` — one stream for every page change: route push / pop / remove / replace
  (dialogs and bottom sheets included) and page changes inside index-driven containers.
  `on<T>()` narrows it to regular pages, popups, all routes or page-index changes.
  Pop / remove / replace events carry the leaving route's return value in `result`.
  Every event node has a `path` that identifies the page: the route path of the hosting page
  joined with the container page's own path (`wrapChildren(paths:)` /
  `wrapItemBuilder(pathBuilder:)`, falling back to the page's name). Switching tabs reports
  `/home/feed` → `/home/trade`; tapping a button inside the `/trade` tab to push a page or show
  a dialog / bottom sheet reports `from.path` as `/home/trade` (a button of `/home` itself
  reports `/home`), and returning reports the same path as `to.path`. A page only counts while it
  is still visible, so after swiping to another tab a navigation without a new tap (a popup shown
  on entering the tab, a timer) reports `/home`, not the tab swiped away from. The path a route
  was left with is recorded even while change events are off or nobody listens, so returning
  after re-enabling them reports the right page.
  `name` stays the route name (or the page's alias). `path` is included in `toMap()`.
  The tracker hooks into the page lifecycle the first time `FlPageTracker` is used, so use it
  once before `runApp`; routes and container pages that already exist at that point are not
  tracked. Apps that never use it pay nothing.
- Stay duration on the same stream — `FlPageTracker.instance.on<FlPageStayEvent>()` reports
  how long each regular page, dialog / bottom sheet and `PageView` / `TabBarView` /
  `IndexedStack` child was visible, with the reason the stay ended (`closed`, `hidden`,
  `background`). `on<T>()` narrows it the same way (`FlPageRouteStayEvent`,
  `FlPopupRouteStayEvent`, `FlRouteStayEvent`, `FlPageIndexStayEvent`), and
  `on<FlTrackEvent>()` gives changes and stays together. A failure while timing never
  affects navigation, lifecycle callbacks or other events.
- `FlPageTracker.changeEventsEnabled` / `stayEventsEnabled` — turn page change events and
  stay durations on and off independently, at any time. Both default to on.
- `FlRouteObserverProxy` — support for nested `Navigator`s.
- `FlPageLifecycleView` — the same events through callbacks, no mixin required.
- `FlPageControllerMixin` — receive the events in a Controller / ViewModel.
- `FlPageRouteMixin`, `FlAppLifecycleMixin`, `FlAnimationLifecycleMixin` — standalone mixins
  for route events, app foreground/background and transition animations.
- `FlStateEventBusMixin` / `FlGlobalEventBus` — a global event bus whose subscriptions are
  cancelled on `dispose`.
