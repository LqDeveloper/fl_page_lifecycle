# fl_page_lifecycle

Android-style page lifecycle for Flutter: `start` / `resume` / `pause` / `stop` on any `State`,
plus first frame, route transition animations, app foreground/background and index-driven
containers (`PageView`, `TabBarView`, `IndexedStack`).

[![license](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

English | [中文](README_zh.md)

---

- [Why](#why-fl_page_lifecycle)
- [Features](#features)
- [Which entry point do I need?](#which-entry-point-do-i-need)
- [Compared with `visibility_detector`](#compared-with-visibility_detector)
- [Compatibility](#compatibility)
- [Installation](#installation)
- [Quick start](#quick-start)
- [Usage](#usage)
- [Event timing](#event-timing)
- [API reference](#api-reference)
- [Dependencies](#dependencies)
- [Notes & caveats](#notes--caveats)

## Why fl_page_lifecycle?

Flutter gives you `initState` and `dispose`. It does not tell you when your page became
*visible* or *interactive* — and those are the moments that matter for video playback,
polling timers, analytics impressions and animations.

Answering "is my page visible right now?" by hand means combining `RouteAware`,
`WidgetsBindingObserver`, `ModalRoute.of(context)!.isCurrent`, a `PageController` listener
and a first-frame callback — and then getting the edge cases right:

- A dialog covers your page. It is still visible, so you want `pause`, not `stop`.
  `isCurrent` returns `false` and cannot tell the difference.
- `pushAndRemoveUntil` fires `didRemove` for a route that is *still* covered by another one.
  A naive `RouteAware` implementation emits a `start` for a page nobody can see.
- An iOS swipe-back starts by reporting an *enter* animation, not a leave one; abandon it halfway and "enter finished" fires a second time.
- Your page is disposed while paused, so the `resume` you were waiting on never arrives.

This package does that bookkeeping once and gives you paired, idempotent callbacks:
**every `start` is followed by a `stop`, every `pause` by a `resume` or a `stop`**, and the
missing half is emitted on `dispose`. Mix in one mixin, override the callbacks you care about;
there is nothing to initialize and nothing to release.

## Features

- Full visibility state machine — `onPageStart` / `onPageResume` / `onPagePause` / `onPageStop`,
  paired and idempotent; popups pause but do not stop
- Route transition animation callbacks, including cancelled iOS swipe-back
- App foreground/background, with phone calls and the notification shade filtered out
- Children of `PageView`, `TabBarView` and `IndexedStack` driven by page index instead of routes
- Nested `Navigator`s supported via a forwarding observer
- Works without touching your class hierarchy — [mixin](#1-page-lifecycle-on-a-state),
  [wrapper widget](#4-no-mixin--wrap-a-widget-instead) or [plain Dart object](#5-lifecycle-in-a-controller--viewmodel)
- Page-scoped global event bus whose subscriptions cancel themselves on `dispose`
- [One exit for every page change](#7-one-exit-for-every-page-change) — routes (dialogs and bottom sheets included) and container page changes on a single stream, ready for analytics
- [Stay duration](#stay-duration) — how long each page, popup and container child was looked at, on the same stream, filtered by type; changes and stays each have a [switch](#switches)
- One third-party dependency (`meta`), no platform channels, no code generation

## Which entry point do I need?

| You want | Use |
|---|---|
| The whole thing on a `State` | [`FlPageLifecycleMixin`](#1-page-lifecycle-on-a-state) |
| The same, for a `PageView` / `TabBarView` / `IndexedStack` child | [`FlPageIndexScope`](#2-pages-inside-an-index-driven-container) + `observePageIndex` |
| Pages inside a nested `Navigator` | [`FlRouteObserverProxy`](#3-nested-navigators) |
| Events without mixing into `State` | [`FlPageLifecycleView`](#4-no-mixin--wrap-a-widget-instead) |
| Events in a Controller / ViewModel | [`FlPageControllerMixin`](#5-lifecycle-in-a-controller--viewmodel) |
| Every page change of the app in one place (analytics) | [`FlPageTracker`](#7-one-exit-for-every-page-change) |
| How long pages, popups and tab pages were looked at | [`FlPageTracker.on<FlPageStayEvent>()`](#stay-duration) |
| Only app foreground/background | `FlAppLifecycleMixin` |
| Only route transition animations | `FlAnimationLifecycleMixin` |
| Only route events, without popup or page-index handling | `FlPageRouteMixin` |

The last three are standalone. **Do not stack them on top of `FlPageLifecycleMixin`** — it
already subscribes to the same sources, and you would receive every event twice.

## Compared with `visibility_detector`

[`visibility_detector`](https://pub.dev/packages/visibility_detector) answers a **geometric**
question: how much of this widget's bounding box is inside the viewport? This package answers a
**navigational** one: is this page the one the user is on? Neither subsumes the other.

| | `visibility_detector` | `fl_page_lifecycle` |
|---|---|---|
| Unit of observation | Any widget, identified by a unique `Key` | A route page or index-driven container child |
| What it reports | `visibleFraction`, `visibleBounds` — continuous | Discrete events: `start` / `resume` / `pause` / `stop` |
| Scrolled out of a `ListView` | Detected — its core use case | **Not** detected |
| Covered by a dialog / bottom sheet | Not accounted for | `pause`, then `resume` when it closes |
| Route push / pop | Not covered | Its core use case |
| App foreground / background | Not covered | Covered, transient interruptions filtered out |
| Setup | None — just wrap a widget | Register `FlRouteObserver` on the `Navigator` |

**Autoplaying video in a feed needs both**: this package tells you the feed page is resumed at
all — otherwise you autoplay on a page the user already left — and `visibility_detector` tells
you which card is on screen. Keep the two signals in separate fields and decide in one place;
do not call `play()` from both callbacks.

## Compatibility

| Item | Requirement |
|---|---|
| Dart SDK | `^3.11.5` |
| Flutter | `>=3.41.9` |
| Platforms | All platforms Flutter supports — no plugin, no platform channels, no `dart:io` |

Platform support is inherited from your Flutter version: this package contains no
platform-specific implementation of any kind.

## Installation

```yaml
dependencies:
  fl_page_lifecycle: ^0.0.6
```

```bash
flutter pub get
```

## Quick start

Two steps. **Skipping the first one is the single most common problem** — without the observer
the four visibility callbacks never fire, and nothing is logged or thrown.

```dart
import 'package:flutter/material.dart';
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

void main() => runApp(const MyApp());

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      // Step 1 — register the observer. Nested Navigators need their own, see below.
      navigatorObservers: [FlRouteObserver()],
      home: const DetailPage(),
    );
  }
}

class DetailPage extends StatefulWidget {
  const DetailPage({super.key});

  @override
  State<DetailPage> createState() => _DetailPageState();
}

// Step 2 — mix it in and override what you need. No init, no dispose.
class _DetailPageState extends State<DetailPage> with FlPageLifecycleMixin {
  @override
  void onPageResume() => debugPrint('visible and interactive');

  @override
  void onPagePause() => debugPrint('covered by a dialog, or leaving');

  @override
  Widget build(BuildContext context) => const Scaffold();
}
```

## Usage

### 1. Page lifecycle on a `State`

**When to use it**: a route page that has to stop doing something while the user is elsewhere —
a video, a polling timer, an animation — and resume when they come back.

```dart
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

class _FeedPageState extends State<FeedPage> with FlPageLifecycleMixin {
  Timer? _poll;
  bool _didLoadHeavy = false;

  // Both switches default to false and must stay constant for the whole lifetime.
  @override
  bool get observeAppLifecycle => true;

  @override
  void onPageContextReady(String? routeName, Object? arguments) {
    // Earliest point where routeName / arguments are readable.
    debugPrint('opened $routeName with $arguments');
  }

  @override
  void onPageResume() {
    _poll = Timer.periodic(const Duration(seconds: 5), (_) => _refresh());
  }

  @override
  void onPagePause() {
    _poll?.cancel();
    _poll = null;
  }

  @override
  void onPageEnterAnimationEnd() {
    if (_didLoadHeavy) return; // may fire twice — see Notes
    _didLoadHeavy = true;
    _decodeLargeImages();
  }

  @override
  void onAppForeground() => _refresh(); // really came back, not just a notification shade

  @override
  void onPageDispose() => _poll?.cancel();

  void _refresh() {}
  void _decodeLargeImages() {}

  @override
  Widget build(BuildContext context) => const Scaffold();
}
```

**Switches**

| Name | Type | Default | Description |
|---|---|---|---|
| `observePageIndex` | `bool` | `false` | Drive visibility by page index instead of routes. Requires an enclosing `FlPageIndexScope` |
| `observeAppLifecycle` | `bool` | `false` | Subscribe to app foreground/background. Costs two global stream subscriptions per instance |

**Readable at any time**

`isPageAppeared`, `isPageResumed`, `isForeground`, `routeName`, `arguments`, `isCurrent`,
`isInPageScope`, `pageIndex`, `currentPageIndex`, `pageScopeDepth`.

**Notes**

- Use `isPageAppeared` to ask "is this page visible" — **not** `isCurrent`, which is `false`
  while a dialog is on top even though the page is fully visible.
- Both switches are read early and must be compile-time constants. Returning
  `widget.something` from them trips an assertion in debug.
- `onPageEnterAnimationEnd` can fire twice: starting an iOS swipe-back moves the animation from
  `completed` to `forward` (you get `onPageEnterAnimationStart`, not leaveStart), and abandoning
  it returns to `completed`. Anything with side effects there must be idempotent.

### 2. Pages inside an index-driven container

**When to use it**: children of a `PageView`, `TabBarView` or `IndexedStack`. They all stay
alive when they scroll out of view, so nothing tells them they went away — `dispose` does not
run and the route did not change.

Wrap the children once on the container side; the page index is injected for you.

```dart
import 'package:flutter/material.dart';
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

class _TabsPageState extends State<TabsPage> {
  final _controller = PageController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PageView(
      controller: _controller,
      children: FlPageIndexScope.wrapChildren(
        controller: _controller,
        children: const [HomeTab(), FeedTab(), MineTab()],
      ),
    );
  }
}

class _FeedTabState extends State<FeedTab> with FlPageLifecycleMixin {
  // Without this the child is treated as an ordinary page: it starts on the
  // first frame and never stops again.
  @override
  bool get observePageIndex => true;

  @override
  void onPageStart() => debugPrint('this tab is now the current page');

  @override
  void onPageStop() => debugPrint('swiped away');

  @override
  void onPageIndexChanged(int from, int to) => debugPrint('$from -> $to');

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
```

`IndexedStack` has no controller, so pass the `ValueListenable<int>` that drives its `index` —
the same object feeds both, so they cannot disagree:

```dart
final _index = ValueNotifier<int>(0);
late final _pages = FlPageIndexScope.wrapChildren(
  controller: _index,
  children: const [HomeTab(), FeedTab(), MineTab()],
);

void onTap(int i) => _index.value = i;

@override
Widget build(BuildContext context) => ValueListenableBuilder<int>(
  valueListenable: _index,
  builder: (context, index, _) => IndexedStack(index: index, children: _pages),
);
```

**Statics on `FlPageIndexScope`**

| Name | Signature | Description |
|---|---|---|
| `wrapChildren` | `({required Listenable controller, required List<Widget> children}) → List<Widget>` | Wrap a child list; index = position |
| `wrapItemBuilder` | `({required Listenable controller, required NullableIndexedWidgetBuilder builder}) → NullableIndexedWidgetBuilder` | Wrap `PageView.builder`'s `itemBuilder` |
| `depthOf` | `(BuildContext) → int` | Scope nesting depth; outermost `0`, `-1` when not in a scope |

**Notes**

- `controller` accepts `PageController`, `TabController` or `ValueListenable<int>`; anything
  else trips an assertion in debug.
- **Scrolling containers commit visibility only once they settle.** `animateToPage(0 → 4)`
  sweeps across the pages in between, but they emit nothing at all — otherwise analytics would
  record three phantom page views. `jumpToPage` creates no scroll activity and commits at once.
  `IndexedStack` has no intermediate state and also commits immediately.
- **When nesting, wrap every layer.** Wrapping only the outer one is not an error: the inner
  child silently binds to the outer scope and never stops when its own container pages away.
  Debug builds print a warning once.

### 3. Nested `Navigator`s

**When to use it**: go_router's `ShellRoute` / `StatefulShellRoute`, auto_route's nested
routers, or a hand-written per-tab stack — anything where more than one `Navigator` is alive
at the same time.

`FlRouteObserver` is a singleton, and Flutter's `Navigator` asserts that one observer instance
is bound to at most one `NavigatorState`. Give the root the singleton and every nested
`Navigator` its own proxy, which forwards into the same subscription table:

```dart
import 'package:flutter/material.dart';
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

class TabStack extends StatelessWidget {
  const TabStack({super.key, required this.builder});

  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    return Navigator(
      // A fresh proxy per Navigator. Reusing one trips the same assertion.
      observers: [FlRouteObserverProxy()],
      onGenerateRoute: (settings) =>
          MaterialPageRoute<void>(settings: settings, builder: builder),
    );
  }
}
```

With go_router the shape is the same — `GoRouter(observers: [FlRouteObserver()])` for the root
and `ShellRoute(observers: [FlRouteObserverProxy()])` for each shell.

**Notes**

- A page only tracks **its own** `Navigator`. When an outer route covers the whole nested
  `Navigator`, the inner page is not notified. If you need that, put a
  `FlPageLifecycleView` around the nested `Navigator` and forward from there.
- `showDialog` defaults to `useRootNavigator: true`. Pass `false` if you want the pages in the
  nested stack to receive `onPagePause`.

### 4. No mixin — wrap a widget instead

**When to use it**: the page is a `StatelessWidget`, its `State` already has the mixins it can
take, or you only want to observe one subtree.

```dart
import 'package:flutter/material.dart';
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

class DetailPage extends StatelessWidget {
  const DetailPage({super.key});

  @override
  Widget build(BuildContext context) {
    return FlPageLifecycleView(
      onStateChanged: (context, state) {
        if (state == FlLifecycleState.onPageResume) debugPrint('resumed');
      },
      onRouteParam: (context, routeName, arguments) => debugPrint('$routeName'),
      child: const Scaffold(),
    );
  }
}
```

**Parameters**

| Parameter | Type | Default | Description |
|---|---|---|---|
| `observePageIndex` | `bool` | `false` | Same meaning as on the mixin |
| `observeAppLifecycle` | `bool` | `false` | Same meaning as on the mixin |
| `onStateChanged` | `FlPageLifecycleCallback?` | `null` | Every `FlLifecycleState` event |
| `onRouteParam` | `FlPageRouteParamCallback?` | `null` | Route name and arguments, once ready |
| `onPageIndexChanged` | `FlPageIndexChangedCallback?` | `null` | Page index changed, `(from, to)`; needs `observePageIndex: true` |
| `child` | `Widget` | required | Returned as-is; adds no layout node |

**Notes**

- Do not look up `InheritedWidget`s from the callback `context` during `onPageInit` or
  `onPageDispose`; the `State` is not attached yet, or is being unmounted. The `onPagePause` /
  `onPageStop` re-emitted when the widget leaves the tree are not affected — they are sent
  from `deactivate`, where `context` works as usual.
- Each instance is a full state machine. A handful per page is free; a few hundred in a list
  is not, especially with `observeAppLifecycle: true` (two global subscriptions each).

### 5. Lifecycle in a Controller / ViewModel

**When to use it**: the code that starts and stops work lives outside the widget tree.

`FlPageControllerMixin` **subscribes to nothing** — the page has to forward events into it.

```dart
import 'package:flutter/material.dart';
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

class DetailController with FlPageControllerMixin {
  @override
  void onPageResume() => debugPrint('start polling');

  @override
  void onPagePause() => debugPrint('stop polling');

  // Note the signature: BuildContext?, not (String?, Object?).
  @override
  void onPageContextReady(BuildContext? context) => debugPrint('$routeName');
}

class _DetailPageState extends State<DetailPage> with FlPageLifecycleMixin {
  final _controller = DetailController();

  @override
  void onLifecycleStateChanged(FlLifecycleState state) {
    super.onLifecycleStateChanged(state); // required
    _controller.onLifecycleChanged(state, context: context);
  }

  @override
  void onPageContextReady(String? routeName, Object? arguments) {
    _controller.setupRouteInfo(routeName, arguments);
  }

  @override
  Widget build(BuildContext context) => const Scaffold();
}
```

**Notes**

- Two forwards are required (`onLifecycleChanged` and `setupRouteInfo`); page index changes
  need a third, since they are not part of `FlLifecycleState`.
- The mixin holds no subscription and therefore has no `dispose` — release your own resources
  in `onPageDispose`.

### 6. Page-scoped global events

**When to use it**: one page has to react to something that happened on another — a login, a
cart update — without wiring a stream through the tree.

```dart
import 'package:flutter/material.dart';
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

class LoginSuccess {
  const LoginSuccess(this.userId);
  final String userId;
}

class _HeaderState extends State<Header> with FlStateEventBusMixin {
  @override
  void initState() {
    super.initState();
    // Pass a method reference, not a closure literal — see Notes.
    observeEvent<LoginSuccess>(_onLogin);
  }

  void _onLogin(LoginSuccess event) => setState(() {});

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

// Anywhere else:
void publish() => FlGlobalEventBus.dispatchEvent(const LoginSuccess('u1'));
```

**Notes**

- Call `observeEvent` **once**, in `initState`. Calling it from `build` grows the subscription
  count on every rebuild. The mixin rejects a duplicate `(type, callback)` pair and asserts in
  debug, but only a method reference can be recognised — a fresh closure literal cannot.
- Calling `observeEvent` after the page is disposed (typically from an async callback) is
  ignored and asserts in debug; otherwise that subscription would never be cancelled and the
  global bus would keep the page alive.
- Events are delivered by their **runtime type**: subscribing to a supertype receives every
  subtype, and subscribing to `Object` receives everything. The type argument of
  `dispatchEvent<T>` plays no part in routing.
- `FlGlobalEventBus.destroy()` is process-wide and `@visibleForTesting`: use it in test teardown
  only. Calling it from `State.dispose` silently kills every other live subscription. The mixin
  already cancels its own on `dispose`.
- On a synchronous bus (`FlEventBus(sync: true)`), firing from inside a listener is allowed: the
  new event is queued until the current one has reached every listener.
- Listeners that fire each other in a cycle (A's listener fires B, B's fires A) are cut off at
  64 levels with a `StateError` instead of freezing the app. This holds for the default
  asynchronous bus as well as the synchronous one.
- `FlEventBus.customController` only accepts a broadcast controller and throws `ArgumentError`
  otherwise.

### 7. One exit for every page change

**When to use**: you want every page change in the app in one place — route push / pop /
remove / replace (dialogs and bottom sheets included) and page changes of `PageView` /
`TabBarView` / `IndexedStack` — typically for analytics, without touching each page.

```dart
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

late final StreamSubscription<FlPageEvent> subscription;

void setUpPageTracking() {
  subscription = FlPageTracker.instance.events.listen((event) {
    // Uniform reporting: both ends carry a name and a kind.
    debugPrint('${event.from?.name} -> ${event.to?.name}');

    // Match on the subtype when you need the details.
    switch (event) {
      case FlPageRouteChangeEvent():
        debugPrint('page ${event.action.name} ${event.route.name}');
      case FlPopupRouteChangeEvent():
        debugPrint('popup ${event.action.name} ${event.route.kind.name}');
      case FlPageIndexChangeEvent():
        debugPrint('${event.from.path} -> ${event.to.path}');
    }
  });
}

// Name a popup with Flutter's own routeSettings.
void showConfirm(BuildContext context) {
  showDialog<void>(
    context: context,
    routeSettings: const RouteSettings(name: 'confirm_delete'),
    builder: (_) => const AlertDialog(title: Text('Delete?')),
  );
}

// Give container pages a path (identity) and a name (alias) through the scope; both line up
// with children and both are optional.
Widget buildTabs(TabController controller) => TabBarView(
  controller: controller,
  children: FlPageIndexScope.wrapChildren(
    controller: controller,
    paths: const ['/feed', '/follow', '/mine'],
    names: const ['Feed', 'Follow', 'Mine'],
    children: const [Text('feed'), Text('follow'), Text('mine')],
  ),
);
```

Pages have **nothing to do**: registering `FlRouteObserver` gives you route events, wrapping
children in `FlPageIndexScope` gives you page-index events. No mixin is required.

**Use `FlPageTracker` once before `runApp`** (subscribing or setting a resolver both count). It
hooks into the page lifecycle the first time it is used: routes already on the stack and
container pages already mounted at that moment are not tracked — no stay duration, and no
page-index events from those pages (routes pushed and pages mounted afterwards are unaffected).
In debug builds a late hook-up prints one console message. Conversely, an app that never touches
`FlPageTracker` pays nothing for it.

**Only one kind of event**: the type argument of `on<T>()` picks the level you receive.

| Subscription | Receives |
|---|---|
| `on<FlPageRouteChangeEvent>()` | Push / pop / remove / replace of regular pages, popups excluded |
| `on<FlPopupRouteChangeEvent>()` | Dialogs, bottom sheets and other popups opening and closing |
| `on<FlRouteChangeEvent>()` | Both of the above: every route event |
| `on<FlPageIndexChangeEvent>()` | Page changes in `PageView` / `TabBarView` / `IndexedStack` |
| `on<FlPageEvent>()` or `events` | Every change event ([stay events](#stay-duration) excluded) |

Page or popup is decided by the event's subject, `route`: dialogs, bottom sheets, other
`PopupRoute`s and routes with `opaque: false` count as popups (`route.isPopup`); everything
else is a page.

```dart
FlPageTracker.instance.on<FlPopupRouteChangeEvent>().listen((e) {
  if (e.action == FlRouteAction.push) debugPrint('opened ${e.route.name}');
});
```

| Event | Fields |
|---|---|
| `FlRouteChangeEvent` (and both subclasses) | `action` (`push` / `pop` / `remove` / `replace`), `route`, `previousRoute`, `previousRevealed`, `routeOnTop`, `isPopup`, `result` |
| `FlPageIndexChangeEvent` | `fromIndex` / `toIndex`, `fromName` / `toName`, `depth`, `path`, `route`, `isOnScreen` |

Both expose `from` / `to` (each with `path`, `name` and `kind`) and `toMap()`. **`path` identifies
the page — report that**; `name` is only a name / alias. `kind` is one of `page`,
`dialog`, `bottomSheet`, `popup` (any other `PopupRoute`), `overlay` (a route with
`opaque: false`) or `indexedPage` (a container page).

**Where names come from**

| Target | Name | When absent |
|---|---|---|
| Routes, dialogs, bottom sheets | `RouteSettings.name` | The result of `FlPageTracker.instance.routeNameResolver`, otherwise `null` |
| Container pages | `wrapChildren(names:)` / `wrapItemBuilder(nameBuilder:)` / `FlPageIndexScope(pageName:)` | `<container>_<index>`, e.g. `TabBarView_1` |

The container part of a default name is inferred from the controller: `PageController` →
`PageView`, `TabController` → `TabBarView`, `ValueListenable<int>` → `IndexedStack`; override
it with `containerName`.

**One path model for every page.** `path` is the route path of the page that hosts it, followed
by the page's own path, one segment per nesting level. Route pages, container pages and the
`from` / `to` of every event follow this one rule.

| Page | `name` | `path` |
|---|---|---|
| Route page `/home` | `/home` | `/home` |
| Tab with path `/trade` and alias `Trade` inside `/home` | `Trade` | `/home/trade` |
| `/spot` nested in `/trade` | its alias | `/home/trade/spot` |
| `/detail` in the own `Navigator` of tab `/feed` | `/detail` | `/home/feed/detail` |

Give a container page its path with `wrapChildren(paths:)` / `wrapItemBuilder(pathBuilder:)` /
`FlPageIndexScope(path:)`. It is **optional**: without one the page's name is used as that
segment (the default name if it has none) — `/home/feed`, `/home/TabBarView_1`. Segments are
joined with exactly one `/`: the leading `/` is optional, and the root route `/` plus `/trade`
gives `/trade`.

| What happened (the home page is `/home`) | `from.path` | `to.path` |
|---|---|---|
| Tab switched from `/feed` to `/trade` | `/home/feed` | `/home/trade` |
| Tapped a button inside the `/trade` page to push `/detail`, or to show a dialog / bottom sheet | `/home/trade` | `/detail` (a popup's name) |
| Tapped a button of the `/home` page itself (outside its tabs) to push `/detail` | `/home` | `/detail` |
| Returned from `/detail` | `/detail` | the `from` recorded when leaving: `/home/trade` or `/home` |

```dart
FlPageTracker.instance.on<FlPageEvent>().listen((e) {
  Analytics.pageView(e.to?.path, from: e.from?.path);
});
```

- In route events `from.name` / `to.name` stay `RouteSettings.name` (`/home`); only `path` gains
  the page — the **page the navigation started from**, judged by where the latest pointer down
  landed: inside a page that has a path or a name **and is still visible when the navigation
  happens** (the deepest one when nested), that page is added; on a button of the route page
  itself, the route's own path is used. Navigation without a tap (a popup shown on entering a
  tab, timers, deep links) follows the same latest pointer down, so after swiping to another tab
  and before tapping the new one, the page swiped away from no longer counts and the route's own
  path is used.
- When returning (the end revealed by pop / remove), `to.path` is the path recorded when that
  route was left, so it matches the earlier `from.path`.
- A page with neither a path nor a name (a banner carousel that is only wrapped in a Scope)
  never appears in a route event's `path`.
- A route that was just pushed has not built its pages yet, so its `path` is the route's own.
- In route events, a route without a name has a `null` `path`, inside a tab's own `Navigator`
  too: it never borrows the tab's path (an unnamed popup in that stack would look like the
  stack's root page), and it does not add its current page either (that would leave a bare
  page path such as `/a`, indistinguishable from a real `/a` route). Name pages and popups with
  `RouteSettings` / `routeSettings`. The pages inside such a route keep their own `path`
  (`/a`) in page change events and `pagePath`, without a route segment.
- When a route name carries a query or fragment (deep links, full web locations), `path` drops
  it from the route segment: on page `/b` inside `/reset?token=abc`, `path` is `/reset/b`.
  `name` stays untouched.
- Only route **change** events add the page. The route in a stay event stops at the route
  itself — that stay may span several tabs; per-tab stays come from `FlPageIndexStayEvent`,
  whose `path` is `/home/trade`.
- Pages that were never built still get their path and name (`jumpToPage`, tab switches without
  animation), because `wrapChildren` / `wrapItemBuilder` hold the table for the whole container.
  A hand-written `FlPageIndexScope(path: ...)` is only known once that page is mounted.

Inside a page, `FlPageLifecycleMixin.pagePath` / `pageName` return the same values and do
**not** depend on `observePageIndex` — that switch only decides whether visibility follows the
page index.

**Notes**

- The stream is **asynchronous**: listeners run in a microtask, never while the `Navigator` is
  flushing its history or during `build`.
- The stream never closes; cancel your own `StreamSubscription`. With no listener, no event
  object is built at all.
- One event per container per page change. Scrolling containers still commit only once
  settled, so `animateToPage(0 → 4)` yields a single 0 → 4. The first resolved index is not a
  change and emits nothing.
- A container that is not on screen (outer container moved away, or its route is covered)
  still emits; tell them apart with `isOnScreen`. Note that `isOnScreen` is also `false`
  while a dialog covers the route.
- When nothing is actually revealed after a `pop` / `remove` (routes cleared by
  `pushAndRemoveUntil`), `to` is `null` and `previousRevealed` is `false`.
- An outer page change does **not** re-emit for the inner container's current page; read
  `path` when you need the full chain.
- `result` is the value the leaving route returned: for pop the argument of
  `Navigator.pop(context, result)` (including what a dialog or bottom sheet closes with), for
  remove the argument of `removeRoute(route, result)`, for replace the `result:` given to
  `pushReplacement` for the route being **replaced**. It is `null` for push and when nothing
  was returned.
- `toMap()` leaves out a route's `arguments` and `result` (any object, not necessarily
  JSON-encodable); read the fields yourself when you need them.
- Events carry names, kinds and arguments only, never the raw `Route`: listeners cannot
  reach the `navigator`, and cached events do not keep departed pages alive.
- The package itself collects, stores and transmits nothing. Route names and `arguments` are
  handed to your listener as they are and may carry user identifiers (such as `/user/123`) or,
  for deep links and full web locations, a query string (such as `/reset?token=…`). `toMap()`
  passes the name through untouched, so strip the query and redact identifiers in your listener
  before reporting, e.g. `Uri.tryParse(name)?.path`. `path` is built by the package with the
  query and fragment already removed from route segments, but user identifiers inside the path
  (such as `/user/123`) are kept as they are — redact them together with `name`.
- Popups that bypass the `Navigator` (`Scaffold.showBottomSheet`, `OverlayEntry`-based dialog
  packages) are not observed. Feed them into the same stream with
  `FlPageTracker.instance.emit(...)`.
- For third-party route types whose `kind` cannot be inferred, set
  `FlPageTracker.instance.routeKindResolver`.

#### Stay duration

**When to use**: you want to know how long each page, popup and tab page was looked at,
without recording a start time in every page and handling "covered" and "backgrounded"
yourself.

Every stretch during which a page is visible ends with one stay event. Pages still do
nothing; you subscribe to the same `FlPageTracker`:

```dart
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

late final StreamSubscription<FlPageStayEvent> staySubscription;

void setUpStayTracking() {
  staySubscription = FlPageTracker.instance.on<FlPageStayEvent>().listen((event) {
    // Uniform reporting: who (page), how long (duration), why it ended (reason).
    debugPrint(
      '${event.page.name} ${event.duration.inMilliseconds}ms ${event.reason.name}',
    );

    // Match on the subtype when you need details.
    switch (event) {
      case FlPageRouteStayEvent():
        debugPrint('page ${event.route.name}');
      case FlPopupRouteStayEvent():
        debugPrint('popup ${event.route.kind.name} ${event.route.name}');
      case FlPageIndexStayEvent():
        debugPrint('tab page ${event.path} #${event.index}');
    }
  });
}
```

The hierarchy mirrors the change events and is narrowed with `on<T>()` the same way:

| Subscribe to | You get |
|---|---|
| `on<FlPageRouteStayEvent>()` | Stays of regular pages |
| `on<FlPopupRouteStayEvent>()` | Stays of dialogs, bottom sheets and other popups |
| `on<FlRouteStayEvent>()` | Both of the above, i.e. every route stay |
| `on<FlPageIndexStayEvent>()` | Stays of `PageView` / `TabBarView` / `IndexedStack` children |
| `on<FlPageStayEvent>()` | Every stay event |
| `on<FlTrackEvent>()` | Change events and stay events together |

| Event | Fields |
|---|---|
| Every stay event | `page` (with `name` and `kind`), `duration`, `startTime`, `endTime`, `reason`, `toMap()` |
| `FlRouteStayEvent` (and its two subclasses) | `route`, `isPopup` |
| `FlPageIndexStayEvent` | `index`, `name`, `depth`, `path`, `route` |

**What counts as one stay.** The rule is the same as for `onPageStart` / `onPageStop`:

| What happened | Result |
|---|---|
| A dialog or bottom sheet opens on top | The page's stay **continues**; the popup gets a stay of its own |
| An opaque regular page covers it | Ends with `hidden`; coming back starts a **new** stay |
| The container moves to another page, an outer container switches away, or the host route is covered | The child's stay ends with `hidden` |
| The route is popped / removed / replaced, or the popup is dismissed | Ends with `closed`, and so do the container children inside it |
| The app goes to the background (switched away on mobile, tab hidden on the web, window minimized on desktop) | Every running stay ends with `background`; pages still visible start again on return. Incoming calls and the notification shade do not count |
| Never shown for a frame (pages passed by `popUntil`, pages skipped by `animateTo`, lower pages of an `initialRoute` stack) | No stay at all |

**Notes**

- Stay events are **not** on `events` (that stream carries change events only), so an
  existing `switch (event)` keeps compiling. Use `on<FlTrackEvent>()` for both families.
  Within one route action the change event comes first, then the stays it ended; for
  container page changes the order between the two is not guaranteed (a child that is not
  kept alive may be recycled first), so do not rely on it.
- **Failures stay contained**: an error anywhere in the timing (a throwing
  `routeNameResolver` / `routeKindResolver` included) drops that one stay event and is
  reported through `FlutterError.reportError`. Navigation, lifecycle callbacks and other
  events are unaffected.
- `duration` is the end time minus the start time (`endTime - startTime`), both read from
  the device's system clock; there is no separate timer. A system time change during a stay
  shows up in the duration, and a negative result (time set backwards) is reported as zero.
- No event objects are built while nobody listens, but timing keeps running, so a late
  subscriber still gets full durations.
- A stay is reported when it ends: if the app is killed in the foreground, the running stay
  is lost. Going to the background already ends stays with `background`, so being reclaimed
  in the background loses nothing.
- Pages inside a nested `Navigator` follow the outer world: they end when their tab is
  switched away or the host route is covered. The inner `Navigator` still needs
  `FlRouteObserverProxy`.
- Popups that bypass the `Navigator` cannot be timed; measure them yourself and report
  `FlPageTracker.instance.emit(FlRouteStayEvent(route: FlRouteInfo(kind: FlPageKind.dialog, name: 'toast'), duration: elapsed))`.
- In tests, inject a clock with `FlPageTracker.instance.debugStayClock` instead of waiting.

#### Switches

Each family has its own switch. Both are on by default and can be flipped at any time,
independently (following user consent or a remote config, for example):

```dart
FlPageTracker.instance.changeEventsEnabled = false; // no page change events
FlPageTracker.instance.stayEventsEnabled = false;   // no stay durations
```

| Switch | Covers | When off |
|---|---|---|
| `changeEventsEnabled` | The `FlPageEvent` family: route push / pop / remove / replace (popups included) and container page changes | Nothing is built or emitted; changes that happen meanwhile are not replayed later |
| `stayEventsEnabled` | The `FlPageStayEvent` family: stays of pages, popups and container children | Timing stops; the stay in progress is **discarded**, no event is emitted for it |

- The two are independent: turning one family off leaves the other untouched.
- Turning stays back on starts a new stay, from that moment, for every page visible right
  then. The time spent switched off is not counted.
- A family that is off does not even call `routeNameResolver` / `routeKindResolver`, and
  events passed to `emit(...)` for it are dropped too.
- Page lifecycle callbacks (`onPageStart` and friends) do **not** depend on either switch.

## Event timing

`FlLifecycleState` has 18 values and its dartdoc is the authoritative timing contract. The
common sequences:

```
push a page      onPageInit → onPageContextReady → onPagePostFrame
                 → onPageStart → onPageResume → onPageEnterAnimationEnd

covered by page  onPagePause → onPageStop   ...back...   onPageStart → onPageResume
covered by popup onPagePause               ...closed...  onPageResume
pop itself       onPageLeaveAnimationStart → onPagePause → onPageStop
                 → onPageLeaveAnimationEnd → onPageDispose
```

Four guarantees the state machine keeps for you:

- **Paired** — a `start` is always followed by a `stop`; `dispose` emits the missing half.
- **Idempotent** — repeated triggers are swallowed; you never get two `start`s in a row.
- **Ordered** — `onPagePostFrame` always precedes the first `onPageStart`, so sizes measured
  there are usable in `start`.
- **Popups pause, they do not stop** — the page is still on screen. A "popup" is a
  `PopupRoute` or any non-opaque route (`opaque: false`).

App events come in two flavours: `onAppResume` / `onAppInactive` / `onAppPause` are the raw
`AppLifecycleState`, while `onAppForeground` / `onAppBackground` are filtered — a pulled-down
notification shade or an incoming call does not trigger them. `FlAppLifecycleMixin` has the same
five callbacks plus `appLifecycleChanged` as `FlPageLifecycleMixin` with `observeAppLifecycle`,
so switching between the two does not change your overrides.

## API reference

| Name | Kind | Purpose | See |
|---|---|---|---|
| `FlPageLifecycleMixin` | mixin | The full page lifecycle state machine | [1](#1-page-lifecycle-on-a-state) |
| `FlRouteObserver` | class | Translates `Navigator` changes into page events. **Must be registered** | [Quick start](#quick-start) |
| `FlRouteObserverProxy` | class | Forwarding observer for nested `Navigator`s | [3](#3-nested-navigators) |
| `FlLifecycleState` | enum | The 18 lifecycle events; `isAppEvent` helper | [Event timing](#event-timing) |
| `FlPageIndexScope` | widget | Pushes the page index down to container children | [2](#2-pages-inside-an-index-driven-container) |
| `FlPageLifecycleView` | widget | Same events via callbacks, no mixin | [4](#4-no-mixin--wrap-a-widget-instead) |
| `FlPageLifecycleCallback` | typedef | `(BuildContext, FlLifecycleState) → void` | [4](#4-no-mixin--wrap-a-widget-instead) |
| `FlPageRouteParamCallback` | typedef | `(BuildContext, String?, Object?) → void` | [4](#4-no-mixin--wrap-a-widget-instead) |
| `FlPageIndexChangedCallback` | typedef | `(BuildContext, int, int) → void` | [4](#4-no-mixin--wrap-a-widget-instead) |
| `FlPageControllerMixin` | mixin | Receive forwarded events in a plain Dart object | [5](#5-lifecycle-in-a-controller--viewmodel) |
| `FlPageRouteMixin` | mixin | Route events and transition animations only | — |
| `FlAppLifecycleMixin` | mixin | App foreground/background only | — |
| `FlAnimationLifecycleMixin` | mixin | Route transition animations only | — |
| `FlLifecycleManager` | class | App foreground/background singleton: `isForeground`, `stream`, `lifecycle` (plus test-only `listen()` / `cancel()`) | [Notes](#notes--caveats) |
| `FlStateEventBusMixin` | mixin | `observeEvent` / `dispatchEvent` in a `State`, auto-cancelled | [6](#6-page-scoped-global-events) |
| `FlGlobalEventBus` | class | Static access point: `observeEvent`, `dispatchEvent`, `configure`, plus test-only `destroy`; not instantiable | [6](#6-page-scoped-global-events) |
| `FlEventBus` | class | Default `FlIEventBus` implementation; `FlEventBus(sync: true)` dispatches synchronously | [6](#6-page-scoped-global-events) |
| `FlIEventBus` | class | Bus interface — implement it to inject a mock in tests | [6](#6-page-scoped-global-events) |
| `FlPageTracker` | class | One exit for page changes and stay durations: `events`, `on<T>()`, `emit`, `changeEventsEnabled`, `stayEventsEnabled`, `routeNameResolver`, `routeKindResolver`, `debugResetResolvers`, `debugStayClock` | [7](#7-one-exit-for-every-page-change) |
| `FlPageEvent` | class | Sealed change event base: `from`, `to`, `toMap()` | [7](#7-one-exit-for-every-page-change) |
| `FlRouteChangeEvent` | class | Route push / pop / remove / replace, either kind below | [7](#7-one-exit-for-every-page-change) |
| `FlPageRouteChangeEvent` | class | Route events of regular pages | [7](#7-one-exit-for-every-page-change) |
| `FlPopupRouteChangeEvent` | class | Route events of dialogs, bottom sheets and other popups | [7](#7-one-exit-for-every-page-change) |
| `FlPageIndexChangeEvent` | class | Container page change | [7](#7-one-exit-for-every-page-change) |
| `FlPageNode` / `FlRouteInfo` / `FlIndexedPageInfo` | class | Snapshot of the page at either end of an event | [7](#7-one-exit-for-every-page-change) |
| `FlTrackEvent` | class | Sealed root shared by change events and stay events: `toMap()` | [7](#7-one-exit-for-every-page-change) |
| `FlPageStayEvent` | class | Sealed stay event base: `page`, `duration`, `startTime`, `endTime`, `reason` | [7](#7-one-exit-for-every-page-change) |
| `FlRouteStayEvent` | class | A route's stay, covering the two below; its factory constructor is for reporting your own | [7](#7-one-exit-for-every-page-change) |
| `FlPageRouteStayEvent` | class | Stay of a regular page | [7](#7-one-exit-for-every-page-change) |
| `FlPopupRouteStayEvent` | class | Stay of a dialog, bottom sheet or other popup | [7](#7-one-exit-for-every-page-change) |
| `FlPageIndexStayEvent` | class | Stay of a container child | [7](#7-one-exit-for-every-page-change) |
| `FlPageKind` / `FlRouteAction` / `FlPageStayEndReason` | enum | Page kind / route action / why a stay ended (`closed`, `hidden`, `background`) | [7](#7-one-exit-for-every-page-change) |
| `FlRouteNameResolver` / `FlRouteKindResolver` | typedef | `(Route) → String?` / `(Route) → FlPageKind?` | [7](#7-one-exit-for-every-page-change) |

## Dependencies

| Dependency | Constraint | Purpose | Used in |
|---|---|---|---|
| `meta` | `^1.17.0` | `@internal` / `@nonVirtual` annotations that keep internal members out of the public contract | `lib/src/lifecycle/fl_route_observer.dart`, `lib/src/mixin/fl_page_route_mixin.dart`, and four more |

That is the only third-party dependency. No platform channels, no code generation, no
transitive UI packages.

## Notes & caveats

**Register `FlRouteObserver`, or nothing route-driven works.** Missing it produces no
exception — the four visibility callbacks simply never fire, while the transition-animation
callbacks keep working because they listen to `ModalRoute.animation` directly. "Animations yes,
visibility no" is the diagnostic signature. Debug builds print a hint once per process.

**Do not stack the entry-point mixins.** `FlPageLifecycleMixin`, `FlPageRouteMixin`,
`FlAppLifecycleMixin` and `FlAnimationLifecycleMixin` subscribe to the same sources and declare
overlapping members. Stacking them delivers some events twice and leaves one state machine
dead. `FlStateEventBusMixin` is the exception and composes with any of them.

**`onPageEnterAnimationEnd` can fire twice.** Starting an iOS swipe-back moves the animation
from `completed` to `forward`, so you get `onPageEnterAnimationStart` (not leaveStart);
abandoning it returns to `completed` and `onPageEnterAnimationEnd` fires again. Network calls or
analytics started there must be idempotent. When the swipe does go back,
`onPageLeaveAnimationStart` fires at the moment the finger lifts. Still put irreversible work in
`onPageLeaveAnimationEnd` or `onPageDispose`.

**Route info is null by the time `onPageDispose` runs.** The mixin re-emits `onPagePause` /
`onPageStop` *before* unsubscribing, so `routeName` and `arguments` are still readable there,
but not in `onPageDispose`. Read them earlier, or cache them in `onPageContextReady`.

**Exceptions thrown from your callbacks do not propagate.** They are reported to
`FlutterError.onError` under the library name `fl_page_lifecycle` so that one page's failure
cannot break another page's events or leak a subscription. Wrap fallible work
(analytics upload, network) in your own `try`/`catch`.

**Two process-wide kill switches.** `FlGlobalEventBus.destroy()` and
`FlLifecycleManager.cancel()` affect every live page and exist for test teardown only;
page-level cleanup is automatic and needs neither. `FlGlobalEventBus.destroy()` and
`FlLifecycleManager.listen()` / `cancel()` are `@visibleForTesting`, so the analyzer flags calls
from app code. After
`FlLifecycleManager.cancel()`,
any new subscription (including a page mounting with `observeAppLifecycle`) resumes forwarding;
merely reading `stream` / `lifecycle` does not. Reading those getters has no side effect and is
safe before `runApp`.

**Do not use `onAppForeground` to ask whether the app is in the foreground.** It is an event,
and a page created while the app is already in the foreground receives no initial one. Read
`isForeground` instead — it is a synchronous state read and does not depend on having
subscribed. It returns false until the engine has reported a lifecycle state, which is the
default in widget tests: call
`tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed)` first.

**A widget leaving the tree gets a re-emitted `onPagePause` / `onPageStop`.** When the route
stays but the widget itself leaves (conditional rendering, a non-kept-alive `PageView` /
`TabBarView` child being swiped away, tab content being swapped), the mixin re-emits this pair
from `State.deactivate` to keep events paired. `context` lookups still work there, `routeName`
and `arguments` are readable, and calling `setState` does not throw — it runs your closure but
no longer schedules a rebuild, since the widget is leaving. Reparenting a widget with a
`GlobalKey` counts as leaving and coming back: it receives pause / stop / start / resume in
that order.

**The route is bound once — do not move a page into another route with a `GlobalKey`.** A
mixin records which route it belongs to the first time it sees a `ModalRoute`, and never
updates it. When a widget with a `GlobalKey` is reparented into a different route (the usual
case: moving a video player into a newly pushed fullscreen page), its `State` keeps receiving
events for the **original** route: it gets `onPagePause` / `onPageStop` the moment the new page
is pushed, even though it is now on top, and only recovers when that page is popped. To share
one player across routes, put the lifecycle on the **page that hosts it** and let the page
drive the player, instead of mixing the lifecycle into the widget that moves.

**When not to use this package.** It answers navigational questions. It does not detect a
widget scrolling out of a `ListView`, or a widget covered by an opaque sibling in the same
route — use `visibility_detector` for the first, and note that neither package handles the
second.

## Example

`example/` is a runnable app covering every entry point, each with a live on-screen event log:

```bash
cd example
flutter run
```

## Using this package with an AI coding assistant

This package is new, so an AI assistant has no training prior for it and will invent API names
that do not exist. [`docs/ai/`](docs/ai/) is a ready-made convention file you can copy into your
own project to prevent that — an `AGENTS.md` covering entry-point selection, the
`resume/pause` vs `start/stop` decision, event ordering, every public signature and a
pre-commit checklist, plus per-scenario recipes and a troubleshooting table.
[`docs/ai/README.md`](docs/ai/README.md) explains where to put it, including the equivalent
locations for Cursor, Copilot, Windsurf, Cline and Claude Code.

## Changelog · License

See [CHANGELOG.md](CHANGELOG.md). Licensed under [MIT](LICENSE).
