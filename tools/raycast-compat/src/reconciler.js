"use strict";

// A minimal mutation-mode React renderer. Host instances are plain objects
// ({type, props, children}); after every commit the container's `onCommit`
// runs and the host serializes the tree into a Tabame render frame. This is
// the same model Raycast describes for its own runtime: a custom reconciler
// produces a render tree that the native app draws.

const React = require("react");
const Reconciler = require("react-reconciler");
const { DefaultEventPriority, NoEventPriority } = require("react-reconciler/constants");

let currentUpdatePriority = NoEventPriority;

function detach(child) {
  const parent = child.parent;
  if (!parent) return;
  const index = parent.children.indexOf(child);
  if (index >= 0) parent.children.splice(index, 1);
  child.parent = null;
}

function append(parent, child) {
  detach(child);
  child.parent = parent;
  parent.children.push(child);
}

function insertBefore(parent, child, before) {
  detach(child);
  child.parent = parent;
  const index = parent.children.indexOf(before);
  if (index < 0) parent.children.push(child);
  else parent.children.splice(index, 0, child);
}

const noop = () => {};

const hostConfig = {
  rendererPackageName: "tabame-raycast",
  rendererVersion: "0.1.0",
  supportsMutation: true,
  supportsPersistence: false,
  supportsHydration: false,
  supportsResources: false,
  supportsSingletons: false,
  supportsTestSelectors: false,
  supportsMicrotasks: true,
  isPrimaryRenderer: true,
  warnsIfNotActing: false,
  scheduleMicrotask: queueMicrotask,
  scheduleTimeout: setTimeout,
  cancelTimeout: clearTimeout,
  noTimeout: -1,

  getRootHostContext: () => ({}),
  getChildHostContext: (parentContext) => parentContext,
  getPublicInstance: (instance) => instance,
  shouldSetTextContent: () => false,

  createInstance(type, props) {
    return { type, props, children: [], parent: null, hidden: false };
  },
  createTextInstance(text) {
    return { type: "#text", text, props: {}, children: [], parent: null, hidden: false };
  },
  appendInitialChild: append,
  finalizeInitialChildren: () => false,
  commitMount: noop,

  prepareForCommit: () => null,
  resetAfterCommit(container) {
    container.onCommit();
  },
  preparePortalMount: noop,

  appendChild: append,
  appendChildToContainer: append,
  insertBefore,
  insertInContainerBefore: insertBefore,
  removeChild: (_parent, child) => detach(child),
  removeChildFromContainer: (_container, child) => detach(child),
  clearContainer(container) {
    container.children = [];
  },

  // React 19 signature: (instance, type, oldProps, newProps, fiber).
  commitUpdate(instance, _type, _oldProps, newProps) {
    instance.props = newProps;
  },
  commitTextUpdate(textInstance, _oldText, newText) {
    textInstance.text = newText;
  },
  resetTextContent: noop,

  hideInstance(instance) {
    instance.hidden = true;
  },
  unhideInstance(instance) {
    instance.hidden = false;
  },
  hideTextInstance(instance) {
    instance.hidden = true;
  },
  unhideTextInstance(instance) {
    instance.hidden = false;
  },
  detachDeletedInstance: noop,

  setCurrentUpdatePriority(priority) {
    currentUpdatePriority = priority;
  },
  getCurrentUpdatePriority: () => currentUpdatePriority,
  resolveUpdatePriority: () => (currentUpdatePriority !== NoEventPriority ? currentUpdatePriority : DefaultEventPriority),

  // Suspense-on-commit and transitions: nothing to wait for in this renderer.
  maySuspendCommit: () => false,
  maySuspendCommitOnUpdate: () => false,
  maySuspendCommitInSyncRender: () => false,
  preloadInstance: () => true,
  startSuspendingCommit: noop,
  suspendInstance: noop,
  waitForCommitToBeReady: () => null,
  getSuspendedCommitReason: () => null,
  NotPendingTransition: null,
  HostTransitionContext: React.createContext(null),
  resetFormInstance: noop,
  requestPostPaintCallback: noop,
  shouldAttemptEagerTransition: () => false,
  trackSchedulerEvent: noop,
  resolveEventType: () => null,
  resolveEventTimeStamp: () => -1.1,

  // View transitions: React consults these on transition and Suspense-retry
  // lanes even without <ViewTransition>. Nothing animates here, so commit
  // synchronously, the way React DOM does without document.startViewTransition.
  suspendOnActiveViewTransition: noop,
  startViewTransition(_state, _container, _types, mutation, layout, afterMutation, spawnedWork) {
    mutation();
    layout();
    if (afterMutation) afterMutation();
    spawnedWork();
    return null;
  },
  startGestureTransition: () => null,
  stopViewTransition: noop,
  addViewTransitionFinishedListener: noop,
  createViewTransitionInstance: () => null,
  applyViewTransitionName: noop,
  restoreViewTransitionName: noop,
  cancelViewTransitionName: noop,
  cancelRootViewTransitionName: noop,
  restoreRootViewTransitionName: noop,
  cloneRootViewTransitionContainer: () => null,
  removeRootViewTransitionClone: noop,
  measureInstance: () => null,
  measureClonedInstance: () => null,
  wasInstanceInViewport: () => true,
  hasInstanceChanged: () => false,
  hasInstanceAffectedParent: () => false,
  getCurrentGestureOffset: () => 0,
  createFragmentInstance: () => null,
  updateFragmentInstanceFiber: noop,
  commitNewChildToFragmentInstance: noop,
  deleteChildFromFragmentInstance: noop,
  isSingletonScope: () => false,

  getInstanceFromNode: () => null,
  getInstanceFromScope: () => null,
  beforeActiveInstanceBlur: noop,
  afterActiveInstanceBlur: noop,
  prepareScopeUpdate: noop,
  bindToConsole: (methodName, args) => Function.prototype.bind.call(console[methodName] || console.error, console, ...args),
};

const reconciler = Reconciler(hostConfig);

/**
 * Mounts `element` into a fresh container. `onCommit` runs after every commit;
 * `onError` receives render errors that no error boundary caught.
 */
function createRoot(onCommit, onError) {
  const container = { type: "#root", props: {}, children: [], parent: null, onCommit };
  const report = (error) => onError(error);
  const root = reconciler.createContainer(
    container,
    1, // ConcurrentRoot
    null,
    false,
    null,
    "",
    report,
    report,
    report,
    noop,
    null,
  );
  return {
    container,
    render(element) {
      reconciler.updateContainer(element, root, null, null);
    },
    unmount() {
      reconciler.updateContainer(null, root, null, null);
    },
  };
}

/** Runs `fn` as a discrete (user input) update, like a click in React DOM. */
function discrete(fn) {
  const previous = currentUpdatePriority;
  try {
    currentUpdatePriority = require("react-reconciler/constants").DiscreteEventPriority;
    return fn();
  } finally {
    currentUpdatePriority = previous;
  }
}

module.exports = { createRoot, discrete };
