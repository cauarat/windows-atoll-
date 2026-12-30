// The island: DOM shell, sizing animation, Mochi placement, mouse handling.
// Mirrors IslandRootView.swift + IslandWindowController.swift.

import { CLOSE_MS, OPEN_DAMPING, OPEN_RESPONSE, Spring, TAB_CLOSE_DAMPING, TAB_CLOSE_RESPONSE, TAB_CONTENT_DELAY_MS, TAB_CONTENT_FADE_MS, Tracked, clamp } from "../core/anim";
import {
  DEFAULT_POSITION, METRICS, RULES_PC, anchorFor, dropPosition, form as formOf, islandOrigin,
  islandX, islandY, panelOrigin, radiusCss, restingRect, zoneAt, zones as dropZones,
  type Bezel, type DropZone, type Form, type IslandAnchor, type Point, type Rect, type Size,
  squareEdge,
} from "../core/anchor";
import { CarryTwin } from "../core/carryTwin";
import { position as displayPosition } from "../core/displays";
import { asleepFor, drawModeFor, foldFor, refoldNeeded, type Fold } from "../core/fold";
import { Gesture, HoverGate, THRESHOLD, handleZone, headerZone } from "../core/grab";
import { AlarmPlayer } from "../core/alarmPlayer";
import { FocusTimer } from "../core/timer";
import { Guard } from "../core/tourGuard";
import { Hydration } from "../core/hydrationStore";
import { Updates } from "../core/updates";
import { WhatsNew } from "../core/whatsNew";
import { Jarvis } from "../core/jarvisStore";
import { JarvisLooks } from "../core/jarvisLooks";
import {
  Bridge, IS_TAURI, onDragDrop, type AsideKind, type AttachedDisplay, type CarryStart, type Dropped, type ScreenInfo,
} from "../core/bridge";
import {
  EXPANDED_CORNER, EXPANDED_W, MESSAGE_BODY_TWO_LINES, emojiTrayHeight, messageBodyWidth,
  VOICE_GAP, VOICE_PLAYER_HEIGHT, VOICE_SCROLLER_ROOM, PHOTO_CAPTION_GAP, photoColumnWidth, photoDisplaySize,
  FILE_ROW_HEIGHT, writingOverflow,
  DOCK_STRIP_W, NOTCH_W, PANEL_H, PANEL_W, TAB_W,
  ROUNDED_CORNER, VIEW_LAYOUTS, WAKE_STRIP_H, WAKE_STRIP_W,
  botGlowColor, botGlowOpacity, botPosition, chatPromptHeight,
  isScreen, islandSize, restingLayout,
  type BotEmoteName, type BotStateName, type IslandMode, type IslandViewName,
} from "../core/layout";
import { pageForView, siteHost } from "../core/pageState";
import { PageHost } from "./pageHost";
import { Sound } from "../core/sound";
import { opensTarget, opensTargetAt, type PillClick } from "../core/pillOpen";
import {
  CLAUDE_CODE_PILL, INTEGRATION_AGENTS, NOTIFICATIONS_PILL, State, sourceForPill, type AgentTask, type InboxMessage } from "../core/state";
import * as ReplyAttachments from "./replyAttachments";
import { BotEngine, hexToRGB } from "../mochi/engine";
import { Greeting, GREETING_COLLAPSE_MS } from "../mochi/greeting";
import { createMiniBot, pruneMiniBots, syncMiniBotStates, tickMiniBots } from "../mochi/minibots";
import { jarvisMoves, jarvisSlot, pruneJarvis, showJarvisDots, tickJarvis } from "../mochi/jarvisLive";
import { jarvisMark } from "../mochi/jarvisMark";
import { UploadCanvas } from "../upload/canvas";
import { USC, UploadSeq } from "../upload/sequence";
import { buildHeader, buildViews, type ViewActions, type ViewHost } from "../views/views";
import { buildCompactSip } from "../views/hydration";
import { BADGE_REACH, TimerBadge } from "../views/timerBadge";
import { jarvisExtraHeight } from "../views/jarvis";
import { h, svg, clear, measureBodyHeight } from "../views/dom";
import { ICONS } from "../views/icons";
import { PILL_LOGOS, siteGlyph } from "../views/logos";
import {
  BEZEL_EAR, CORNER_RADIUS, DISC, EAR_RADIUS, MAX_CHARACTERS, dragY, drawnIndex, dropIndex, handleArc, hasCue, islandOutlineD, outlinePath,
  pickerOrigin, pickerSize,
  movableRange, pinnedID, removable, reordered, slotAt, slotCenter, slotKey, slotsFor, tabHeight as tabHeightFor,
  type Drag, type Slot,
} from "../core/tab";
import { RING_MARKS, buildDisc, buildSlots } from "./tabSlots";
import { builtInTask, tabCanPin, tabHasMascot } from "../core/tabPins";
import { ATO_PILL, AtoDriver, atoFestiveFrom, atoStateFor, drawAtoInBotFrame, reactionFrom } from "../ato/view";
import type { RestingState } from "../core/replica";
import { type Blob, homeward } from "../core/mitosis";
import { reducedMotion } from "../core/motion";
import {
  DIAMETER as RING_D, blocked as ringBlocked, drawn as ringDrawn, edgeAction, placed as ringPlaced,
  placedCentres, placedChromeBounds, reveal as ringReveal, visible as ringVisible,
  type EdgeButton, type PlacedEdgeButton, EDGE_ACTIONS } from "../core/edgeRing";
import { IslandStateMachine } from "./fsm";
import { SendGlow, SendGlowLayer, type Place as GlowPlace } from "./sendGlow";
import { browserDisplays, screenOf } from "./browserDesk";
import { DragTour, type TourIsland } from "./dragTour";
import { TourLight, TourStage } from "./tourStage";
import type { CaptionButton, CaptionState } from "../aside/caption";
import { Asides } from "./asides";
import { DisplayPicker } from "./displayPicker";
import { TwinLayer, blobOf, flightFrame, rectOf } from "./twin";
import { TimerLight, TimerLightLayer } from "./timerLight";
import { NewYear, NewYearLayer, type NewYearHost } from "./newYear";
import { CARD_H, CARD_RESPONSE, lightLine, type Seat } from "../core/newYear";
import { BAND as SNOW_BAND, SnowLayer } from "./snowLayer";
import { ChristmasMusic, mediaCommand } from "./christmasMusic";
import type { RingDo } from "../core/appRing/protocol";
import { NowPlayingControls } from "../views/nowplaying";
import { Composer } from "./composer";
import { holdsCard, writesOnCard } from "../core/compose";
import { transcriptLine } from "../core/voiceTranscript";
import * as VoiceNote from "./voiceNote";
import { messageMedia } from "../core/messageMedia";
import { isFestiveSeason } from "../mochi/character";
import { t } from "../core/i18n";
import { GREETING_KEYS, dayPeriod, greetingName } from "../core/greetingName";
import * as VoicePlayer from "./voicePlayer";

const BOT_OVERHANG = 40;
/** ChatGPT's row Mochi: the side of his canvas, `WebChatIslandView`'s 34 × 34. */
const ROW_MOCHI = 34;
/**
 * How long a view takes to fade out once another has taken its place — the
 * Mac's `.easeIn(duration: 0.16)`, and `.view`'s transition in style.css.
 */
const VIEW_FADE_OUT_MS = 160;

/**
 * How long the pointer has to stay in a bottom wake strip before Mochi peeks.
 * Long enough that crossing it on the way to the tray does nothing, short
 * enough that aiming for it still feels immediate.
 */
const WAKE_DWELL_MS = 220;
/**
 * The same, for a bar put down out in the open: it lies in the middle of
 * somebody's screen, or on the way from one display to the next, and a pointer
 * crossing it is not asking for it. `IslandWindowController.freeHoverDelay`.
 */
const FREE_HOVER_DELAY_MS = 180;
/** After the card's own fold, before the walkthrough takes the island. */
const TOUR_AFTER_CARD_MS = 450;
/** The card of what a version brought is held this long at least, seconds: it is an invitation, read before it is answered. */
const NEWS_HOLD_S = 15;
/**
 * How long after the island followed the pointer to another display a hover is
 * the island arriving under it rather than the pointer coming to the island.
 */
const HOP_SETTLE_MS = 250;
/**
 * How long a card takes to grow out of a docked tab, or fold back into one:
 * the tab's spring, near enough settled. `IslandMotion.tabMorphDuration`.
 */
const TAB_MORPH_MS = 600;
/** What is on the year's card goes this fast, as the card folds. */
const YEAR_FADE_OUT_MS = 300;
/** A closing card's contents fade in this, held to the bezel they fold into. `IslandMotion.contentFadeOut`, and a little over. */
const CONTENT_FADE_OUT_MS = 160;
const CONTENT_HOLD_MS = CONTENT_FADE_OUT_MS + 60;
/** The tab's column on its way out as a card opens over it. */
const TAB_CONTENT_LEAVE_MS = 100;
/** Under this much of a shoulder the outline is the plain rectangle's. */
const SHOULDER_GONE = 0.02;
/** How far past a side strip the hand may stray before the carried tab lies back down. */
const DOCK_STICK = 24;
/** The jolt of a neck snapping, or of two halves becoming one: wider, then taller, then still. */
const KICK_MS = 600;
const KICK: Keyframe[] = [[0, 1, 1], [0.3, 1.07, 0.92], [0.44, 0.95, 1.08], [0.66, 1.02, 0.98], [1, 1, 1]]
  .map(([offset, x, y]) => ({ offset, transform: `scale(${x}, ${y})`, easing: "ease-in-out" }));
/** A duplicate is put down first, and then both halves feel it. */
const COPIED_KICK_MS = 160;
/** The map of the displays, after a drop. */
const MAP_AFTER_DROP_MS = 250;

/**
 * How long after a landing a leave is not taken at its word. The window
 * shrinking from the carry's surface to the island under a hand that has not
 * moved can say the pointer left, and a stale cursor report from the surface
 * can say it is somewhere else; either would end the quiet after the drop
 * (`HoverGate`) with the hand still on the island, which then opens under it.
 */
const LANDING_SETTLE_MS = 500;

/**
 * The views an open card cannot be carried from: the greeting, and the drop,
 * which is not a card with a header to hold — `canGrab` on the Mac. A screen
 * holds itself open, which rules it out on its own.
 */
const NOT_CARRIED: ReadonlySet<IslandViewName> = new Set(["greeting", "upload", "uploading", "choose"]);

/** Same margin as the Rust hit test (src-tauri/src/island.rs). */
/** Slack around the island that still counts as reaching it. */
const ENTER_MARGIN = 14;
/**
 * Slack around an open island that still counts as being on it.
 *
 * Wider than `ENTER_MARGIN` on purpose: opening asks the pointer to arrive
 * somewhere specific, closing asks it to clearly leave. Without the gap a
 * cursor resting on the boundary crosses it several times a second and the
 * island chatters.
 */
const STAY_MARGIN = 28;

/** The three views the drop sequence owns; leaving them stops the engine. */
const UPLOAD_VIEWS: ReadonlySet<IslandViewName> = new Set(["upload", "uploading", "choose"]);

/**
 * The views with a text field. These are the only times the island is allowed
 * to take keyboard focus — it is a non-activating window the rest of the time,
 * so whatever you were typing in keeps the cursor.
 */
const FIELD_VIEWS: ReadonlySet<IslandViewName> = new Set(["prompt", "message", "compose", "direct"]);

/**
 * The field views that are only ever there because they were asked for — the
 * chat from its tab, "New message" and the direct card from a mascot's fan —
 * so taking the keyboard as they appear is answering a request. The message
 * card is not one: it appears because somebody else wrote.
 */
const ASKED_FOR_VIEWS: ReadonlySet<IslandViewName> = new Set(["prompt", "compose", "direct"]);

/** The two hydration cards: the only views where Mochi is drawn as a glass. */
const WATER_VIEWS: ReadonlySet<IslandViewName> = new Set(["hydration", "sip"]);
/** The water in him: cyan, or grey while reminders are paused. */
const WATER_COLOR = hexToRGB("#22D3EE");
const WATER_PAUSED = hexToRGB("#94A3B8");

/** Seconds between the drop and the moment the progress bar starts filling. */
const PRE_PROGRESS = USC.T_PROG_START - USC.T_DROP;

const modeOrder = (m: IslandMode) => (m === "hidden" ? 0 : m === "compact" ? 1 : 2);

/**
 * The island in the hand — "Carrying the island" below: `carrying` while it
 * follows the pointer on the surface Rust made of its window, `landing` while
 * it glides into the spot it was let go on.
 */
interface Carry {
  phase: "carrying" | "landing";
  /** The carried island's centre, from the pointer, logical px: what the drop is aimed with. */
  offset: { x: number; y: number };
  /** The pointer on the surface, in its display's logical px. */
  pointer: { x: number; y: number };
  /** The display the surface covers: the space the zones and the pointer are in. */
  screen: ScreenInfo;
  work: Rect;
  zones: DropZone[];
  /** The zone under the pointer, lit. */
  hot: DropZone | null;
  /** The bar it rests as — or the tab, over a side strip, that it would dock as. */
  form: Form;
  /** The glide is over and Rust has been asked for the window back. */
  settling: boolean;
  /** Every display's key, the main one first. */
  keys: string[];
  /** Where it was picked up: what a copy leaves behind, and Escape goes back to. */
  home: { screen: ScreenInfo; position: string } | null;
  /** Alt splits it in two — core/carryTwin.ts. */
  twin: CarryTwin;
  alt: boolean;
  /** On its way back there: from where, to where, and whether a half stands there to join. */
  homeward: { from: Blob; to: Rect; joins: boolean } | null;
  /** Moved by the walkthrough's hand, not by the person's (island/dragTour.ts). */
  demo: boolean;
  /** At rest on the walkthrough's surface: drawn as the resting island it is. */
  parked: boolean;
}

/** Where the island would land: what its outline there is drawn from — `IslandLandingMark`. */
interface LandingMark {
  rect: Rect;
  tab: boolean;
  bezel: Bezel | null;
  /** The same for every spot along one strip, and different for each place. */
  place: string;
}

/**
 * A card's contents while the shape around them is on its way: the size they
 * keep, so they are not laid out again at every size the fold passes through.
 * `foldSize` and `tabMorph` in IslandRootView.
 */
interface CardFold {
  /** The size of the card that is closing; the open one's own while it grows. */
  size: Size | null;
  /** On a docked tab they shrink and grow with the card, whole. */
  tab: boolean;
  /** `performance.now()` when the motion is over. */
  until: number;
  /** The year's card goes as it came, by its whole size, and is out by then. */
  gone?: number;
}

/** A lift asked for and not answered yet — `requestLift`. */
interface Lifting {
  /** Let go meanwhile: put down the moment the surface is up. */
  released: boolean;
  /** Something else took the press meanwhile. */
  cancelled: boolean;
  /**
   * Put down by Rust before the answer arrived — its poll saw the button come
   * up first. Landed the moment the island is in the hand.
   */
  dropped: Dropped | null;
}

/** A display's work area inside it, in its own logical px — `ScreenInfo`'s two rectangles made one. */
function workOf(s: ScreenInfo): Rect {
  return { x: s.workX - s.x, y: s.workY - s.y, w: s.workWidth, h: s.workHeight };
}

/** `CGRect.intersection`'s answer for two that meet, and nothing for two that do not. */
function intersect(a: Rect, b: Rect): Rect {
  const x = Math.max(a.x, b.x);
  const y = Math.max(a.y, b.y);
  const w = Math.min(a.x + a.w, b.x + b.w) - x;
  const h = Math.min(a.y + a.h, b.y + b.h) - y;
  return w < 0 || h < 0 ? { x, y, w: 0, h: 0 } : { x, y, w, h };
}

const SVG_NS = "http://www.w3.org/2000/svg";

export class Island implements TourIsland {
  readonly fsm = new IslandStateMachine();

  private root: HTMLElement;
  private islandEl!: HTMLElement;
  private clipEl!: HTMLElement;
  private contentEl!: HTMLElement;
  private viewsEl!: HTMLElement;
  private botCanvas!: HTMLCanvasElement;
  /** The docked tab's column, beside the island like the ring (island/tabSlots.ts). */
  private tabSlotsEl!: HTMLElement;
  /** The card the "+" opens. */
  private pickerEl!: HTMLElement;
  /** What the column was last built from, so it is rebuilt only on a change. */
  private tabKey = "";
  /** The slot under the pointer on a resting tab, for its hover. */
  private tabHover: number | null = null;
  /**
   * A press on one of a resting tab's pinned buttons. Dragged, it moves the
   * button along the column rather than carrying the tab — the handle, Mochi
   * and the "+" carry. The slot, and where the press was (screen coordinates,
   * as `gesture` keeps them); then the drag itself, while there is one.
   */
  private tabPress: { slot: number; x: number; y: number } | null = null;
  private tabDrag: Drag | null = null;
  private pickerOpen = false;
  /** The press that closed the picker landed on the "+" itself: its release must not reopen it. */
  private pickerClosedByPress = false;
  /** How many slots the tab was last drawn with, so a tab that grows moves its window once. */
  private lastTabSlots = 0;
  /** Ato's orb, for while Ato is in focus — kept beside the engine, not instead of it. */
  private readonly ato = new AtoDriver(true);
  private botGlow!: HTMLElement;
  private greetingCanvas!: HTMLCanvasElement;
  private miniGrid!: HTMLElement;
  /** The time left, in the closed bar. */
  private compactTimer = new TimerBadge();
  /** The same as a light, around the island. */
  private readonly timeLight = new TimerLightLayer();
  /** The turn of the year: its light, and its fireworks. */
  private readonly yearLight = new NewYearLayer();
  /** The little glass on the closed island while a reminder waits for an answer. */
  private compactSip = buildCompactSip();
  private countdown!: HTMLElement;
  /** Snow on the island's floor, in season. */
  private snow = new SnowLayer();
  /** What a sent message lights: the black, and around it. */
  private glow = new SendGlowLayer();
  /** The walkthrough's pointer, key and paper, and its white light on the island. */
  readonly tourStage = new TourStage();
  readonly tourLight = new TourLight();
  private wakeStrip!: HTMLElement;
  private ringEl!: HTMLElement;
  /** Where a carried island can be let go of to land somewhere exact: under the island. */
  private zonesEl!: HTMLElement;
  /** The outline of where it would land. */
  private landingEl!: SVGSVGElement;
  private landingPath!: SVGPathElement;
  private mark: LandingMark | null = null;
  /** The half that is not in the hand, and what is said about it. */
  private twinLayer = new TwinLayer();
  /** No window is given back before the jolt is over. */
  private kickUntil = 0;
  /** The arc under a docked tab that pulls it along its edge, and the band that catches the press. */
  private handleEl!: HTMLElement;
  private handlePath!: SVGPathElement;
  /** The buttons currently on the border, in the order `State.edgeButtons` gave. */
  private ring: { el: HTMLElement; button: EdgeButton }[] = [];
  /** Where each disc is drawn, as the open island last worked it out: a card folding keeps it. */
  private ringPlaces: PlacedEdgeButton[] | null = null;
  /** What the ring was built from, so it is only rebuilt when it changes. */
  private ringKey = "";
  /** Mirrored from the settings so the frame loop never reaches into State. */
  private position: string = DEFAULT_POSITION;
  /**
   * The work area of the display the island is on, in logical pixels.
   *
   * Only a dropped point reads it — the six names answer without it — so the
   * placeholder here is never seen: Rust sends the real one with `boot` and
   * again on every `screen-changed`, both of which land before a free position
   * can have been chosen.
   */
  private area = { w: 1920, h: 1080 };
  private anchorGeom: IslandAnchor = anchorFor(DEFAULT_POSITION, 1920, 1080);
  /**
   * The display the island is on, as Rust last said: its key, which is whose
   * spot in `displayPositions` the island takes, and its size and work area in
   * its own logical px, y-down from its top-left — what the ring's room and
   * the zones are worked out in.
   */
  private screenKey = "";
  private screenSize: Size = { w: 1920, h: 1080 };
  private screenWork: Rect = { x: 0, y: 0, w: 1920, h: 1080 };

  /**
   * A press that may become a carry, and the carry itself — core/grab.ts.
   *
   * A press on the resting island opens it on the way back up, as the Mac's
   * does (`leftMouseUp`), unless it travels 4 px first: then it lifts.
   */
  private gesture = new Gesture();
  /** The press on the resting island that opens it when it comes up, unless it carried it. */
  private pendingClick = false;
  /**
   * Shuts the island under the hand that just put it down, until that hand has
   * left it once — opening there would undo the drop the moment it happened.
   */
  private hoverGate = new HoverGate();
  /** When the window was last handed back after a carry — `LANDING_SETTLE_MS`. */
  private landedAt = -Infinity;
  /** From the lift until the island has landed. See `lift`. */
  private carry: Carry | null = null;
  /** Asked Rust for the surface, and not answered yet. */
  private lifting: Lifting | null = null;
  /**
   * Where the carried island's centre is from the pointer. Sprung, as the
   * Mac's `carriedCentre` is: a card glides in under the hand as it shrinks,
   * and a landing glides from where it was let go into its spot.
   */
  private carryX = new Spring(0, OPEN_RESPONSE, OPEN_DAMPING);
  private carryY = new Spring(0, OPEN_RESPONSE, OPEN_DAMPING);
  /** A card that arrived mid-carry: it waits for the island to land. */
  private pendingCarryView: IslandViewName | null = null;
  /** True where Rust has no global cursor to read and the page drives the carry. */
  private pageCursor = false;
  /** Set while the pointer waits out the dwell on a bottom wake strip. */
  private wakeDwell: number | null = null;

  private header!: ViewHost;
  private views!: Map<IslandViewName, ViewHost>;
  /** Puts ChatGPT and the site over the cards their views draw — island/pageHost.ts. */
  private pages!: PageHost;
  /** The reply field has the cursor: what `setPinned` was last told. */
  private fieldHeld = false;
  /** Words are on the card for writing to somebody — `AppState.composeHasDraft`. */
  private draftHeld = false;
  /**
   * Set while `dropCaret` takes the caret out of a view that has gone: the
   * field it was in is letting go because its card went, not because the
   * user left it.
   */
  private fieldLeftWithView = false;
  /** Kept so the views can be built a second time when the language changes. */
  private viewActions!: ViewActions;
  private uploadCanvas!: UploadCanvas;

  private width = new Tracked(NOTCH_W);
  private height = new Tracked(0);
  private radius = new Tracked(ROUNDED_CORNER);
  /** How much of the docked tab's outline there is: 0 a rectangle, 1 its shoulders grown in. */
  private shoulder = new Tracked(0);
  /** How far off its bezel it has been lifted: the two corners on it round with this. */
  private lifted = new Tracked(0);
  /** How far open the island is, which is how much of its ring shows. */
  private ringOpen = new Tracked(0);
  /** Until then the island moves on the docked tab's own spring, both ways. */
  private tabMotionUntil = 0;
  private cardFold: CardFold | null = null;
  /** `placeCard` has written on the contents, and has to take it off again. */
  private cardPlaced = false;
  /** The tab's column is fading out under an opening card until then; 0 when it is not. */
  private tabLeavingUntil = 0;
  /** When the island last followed the pointer to another display. */
  private hoppedAt = -Infinity;
  private botCx = new Spring(46);
  private botCy = new Spring(16);
  private botSize = new Spring(10);

  private engine = new BotEngine();
  /**
   * ChatGPT's row Mochi: an engine and an orb of his own, as the Mac's row has
   * a `BotCanvasView` of its own beside the island's — dressed from the same
   * state every frame, drawn into the row's canvas while the view is up
   * (`drawRowBot`). Made again each time the row comes to have a Mochi at all
   * (`liveRow`), which is how long the Mac's lives.
   */
  private rowEngine = new BotEngine();
  private rowAto = new AtoDriver(true);
  /** `rowEngine` is the row's Mochi as of now, rather than one left from an earlier opening. */
  private rowLive = false;
  /** ChatGPT's view was up, with its Mochi, on the last frame. */
  private rowWasUp = false;
  /** When it last stopped being up: he is drawn on through the view's fade. */
  private rowLeftAt = Number.NEGATIVE_INFINITY;
  /** The row's canvas, looked up again once the views have been built again. */
  private rowCanvas: HTMLCanvasElement | null = null;
  private greeting = new Greeting();
  /** The Christmas music setting and the master switch, as last applied. */
  private christmasWasOn = true;

  private running = false;
  /** Set once `start()` has run: it subscribes, and a second time would double every answer. */
  private started = false;
  private lastFrame = 0;
  private dirty = true;
  private canvasPx = 0;

  // Rust starts the window at full size so the launch greeting has room.
  /** What Rust has been asked for. Set the moment the request goes out. */
  private collapsed = false;
  /**
   * What the window actually is, which is what the island is drawn against.
   *
   * Apart from `collapsed` because the resize is an IPC round trip: through one
   * the island has to go on using the panel's offsets, while everything that
   * decides what to ask Rust for next has to know the request is already out.
   * Which of the two small windows it is matters to a docked island, which is
   * drawn in both — `origin`.
   */
  private windowFold: Fold = "panel";
  private collapseTimer: number | null = null;
  /** A collapsed window asked for again (`refoldNeeded`), and not answered yet. */
  private refolding = false;
  /** `enabled` as of the last `applySettings`, to catch the switch coming on. */
  private wasEnabled = true;
  private wasInIsland = false;
  /** Last shape handed to Rust for the click-through test. */
  private pushedRect = { x: -1, y: -1, w: -1, h: -1 };
  /**
   * Whether the pointer is over the island as far as opening it goes — what
   * `HoverGate` lets through of `wasInIsland`. The machine hears its edges.
   */
  private wasHovering = false;
  private homeCollapseAt: number | null = null;
  /** The voice message whose words the open card was last waiting for. */
  private awaitedWords: string | null = null;
  /**
   * A card that arrived while the greeting was still playing.
   *
   * The greeting owns the island until it has run its course, so `alert()`
   * parks the view here instead of expanding onto it; the `coucou` → `petit`
   * arm of `wireFsm` hands it on once the canvas has folded.
   */
  private pendingAlertView: IslandViewName | null = null;

  // Bot hover → love (IslandWindowController.botHoverIn)
  private botHovering = false;
  private botHoverTimer: number | null = null;
  private lastLoveTime = 0;
  private botHoverStart = { x: 0, y: 0 };

  private confusedRecovery: number | null = null;
  private prevViewBeforeConfused: IslandViewName = "overview";
  private lastSyncedView: IslandViewName | null = null;
  /**
   * The view `screenChanged` last saw. Every route to a new view goes through
   * it; one that wrote `State.view` directly is caught by the difference.
   */
  private screenView: IslandViewName | null = null;

  /** Drop sequence bookkeeping: last tick played, and whether the ✓ has fired. */
  private uploadTens = 0;
  private uploadDone = false;

  constructor(root: HTMLElement) {
    this.root = root;
    // Asked for the card each time rather than handed one: the views are built
    // again when the language changes.
    this.pages = new PageHost((label) => {
      const view = label === "webchat" ? "webchat" : "web";
      return this.views?.get(view)?.el.querySelector<HTMLElement>(".page-card") ?? null;
    }, () => this.ensureRunning());
    this.build();
    this.wireFsm();
    this.wireInput();
    this.watchPointer();
    this.engine.onDizzy = () => this.handleDizzy();
    this.greeting.onComplete = () => this.fsm.greetComplete();
    // A voice message still being written down has nothing to read yet, and its
    // card does not fold on that. See `watchForWords`.
    this.fsm.awaitsWords = () => this.messageAwaitingWords() !== null;
    State.subscribe(() => {
      this.watchForWords();
      this.dirty = true;
      this.ensureRunning();
    });
  }

  /**
   * The message on the open card whose words are still being written, if that
   * is what the card shows. `messageAwaitingWords` in IslandWindowController.
   */
  private messageAwaitingWords(): string | null {
    if (State.mode !== "expanded" || State.view !== "message") return null;
    const message = State.activeMessage;
    if (!message?.audio) return null;
    return transcriptLine(message.audio.transcriptStatus) === "writing" ? message.id : null;
  }

  /**
   * The words of the voice message on the card arrived, or it turned out there
   * are none: the card's time to be read starts here.
   */
  private watchForWords() {
    const before = this.awaitedWords;
    this.awaitedWords = this.messageAwaitingWords();
    if (before === null || this.awaitedWords !== null) return;
    if (State.mode !== "expanded" || State.view !== "message") return;
    if (State.activeMessage?.id !== before || !this.fsm.wordsCame()) return;
    this.homeCollapseAt = performance.now() + this.fsm.holdDurationMs;
  }

  // ── DOM ─────────────────────────────────────────────────────────────────────

  private build() {
    const actions: ViewActions = {
      setView: (v) => this.setView(v),
      // The header's X and a card's OK. Through `dismiss`, so on a screen the X
      // puts it away the way the screen's own X does.
      collapse: () => this.dismiss(),
      closeScreen: () => this.closeScreen(),
      setFocus: (id) => {
        Sound.play("blip");
        this.openPill(id);
      },
      openTerminal: () => {
        const cwd = State.focusTask?.sessionCwd ?? null;
        void Bridge.openInVSCode(cwd);
      },
      // The ↗ button — same targets as openPillTarget() on macOS, and the
      // same method here, so the button and two clicks cannot drift
      // apart. It stays a single click: it is the explicit "open the thing",
      // for anyone who would rather not count clicks.
      openTarget: () => {
        const task = State.focusTask;
        if (task) this.openPillTarget(task.id);
      },
      openUrl: (url) => {
        if (url) void Bridge.openUrl(url);
      },
      decide: (d) => {
        const req = State.pendingApproval;
        void Bridge.log(`decide ${d} req=${req?.requestId ?? "none"}`);
        if (!req) return;
        Sound.play(d === "deny" ? "blip" : "approve");
        void Bridge.approvalDecision(req.requestId, d);
        State.pendingApproval = null;
        State.isPinned = false;
        this.fsm.pinned = false;
        State.updateTask("integration_claude", "working");
        State.setPillBadge("integration_claude", null);
        this.setView(State.defaultView());
      },
      toggleSound: () => {
        this.toggleSound();
      },
      setVolume: (v) => {
        State.settings.soundVolume = v;
        Sound.setVolume(v);
        void Bridge.saveSettings(State.settings);
        State.notify();
      },
      setAutoClose: (s) => {
        State.settings.autoCloseInterval = s;
        this.fsm.notificationHoldDelay = s;
        void Bridge.saveSettings(State.settings);
        State.notify();
      },
      openSettingsWindow: (section) => void Bridge.openSettingsWindow(section),
      // The reply box holds the island open while it has the cursor, the same
      // way an approval waiting for an answer does. Letting go goes through
      // `letFieldGo`: what the click that took the caret does next decides it.
      focusField: (on) => {
        if (on) void Bridge.focusWindow(true);
        else this.letFieldGo();
      },
      setPinned: (on) => {
        // An approval waiting on its card pinned the island itself (hooks.ts),
        // and that pin is not the field's to take: the reply field the card
        // took the place of letting go is not the approval being answered.
        const pinned = on || (State.view === "approval" && State.pendingApproval != null);
        State.isPinned = pinned;
        this.fsm.pinned = pinned;
        this.fieldHeld = on;
        this.fsm.heldOpen = this.holdsOpen();
        if (on) {
          this.fsm.cancelTimers();
          this.homeCollapseAt = null;
        } else {
          State.lastActivity = performance.now();
          // Nothing else restarts the close timer once the cursor has already
          // left: without this the island would simply stay open for good.
          // Not for a field let go because its card went: the card that took
          // its place keeps its own terms, as on the Mac, where the reply card
          // going lets go of `isReplying` and starts nothing.
          if (!this.wasInIsland && !this.fieldLeftWithView) this.fsm.mouseLeft();
        }
        State.notify();
      },
      noteDraft: (words, choosing) => this.noteDraft(words, choosing),
      awaitPointer: () => this.waitForPointerAgain(),
      blip: () => Sound.play("blip"),
      startTour: () => this.acceptTour(),
    };

    this.wakeStrip = h("div", { id: "wake-strip" });
    this.botGlow = h("div", { id: "bot-glow" });
    this.botCanvas = h("canvas", { id: "bot-canvas" });
    this.greetingCanvas = h("canvas", { id: "greeting-canvas" });
    this.miniGrid = h("div", { id: "mini-grid" });
    this.countdown = h("div", { id: "countdown" });

    this.header = buildHeader(actions);
    this.viewActions = actions;
    this.views = buildViews(actions, () => this.animateGeometry(false));
    this.viewsEl = h("div", { id: "views" });
    for (const v of this.views.values()) this.viewsEl.append(v.el);
    this.contentEl = h("div", { id: "content" }, this.header.el, this.viewsEl);

    // The drop sequence draws the card, the bar and its own Mochi. It sits under
    // the header, which stays visible on top of it exactly as on macOS.
    this.uploadCanvas = new UploadCanvas({
      ask: () => {
        State.promptContext = State.droppedFile
          ? { kind: "file", name: State.droppedFile.name, path: State.droppedFile.path }
          : null;
        this.setView("prompt");
      },
      cancel: () => this.setView(State.defaultView()),
    });

    this.clipEl = h(
      "div",
      { id: "island-clip" },
      // A docked tab's snow, under whatever the tab holds.
      this.snow.foot,
      this.greetingCanvas,
      this.uploadCanvas.el,
      this.contentEl,
      // Last, over the cards: faint, and white, so it can only lighten.
      this.snow.fall,
    );
    this.islandEl = h(
      "div",
      { id: "island" },
      // The light of a sent message, straight on the black.
      this.glow.wash,
      this.tourLight.wash,
      // The snow on the floor: first, so everything else draws over it, and
      // outside the clip, with a clip of its own, so it can run out onto the
      // ears a bar grows against the bottom of the screen (`applyGeometry`).
      this.snow.el,
      this.clipEl,
      this.botGlow,
      this.botCanvas,
      this.miniGrid,
      this.compactTimer.el,
      this.compactSip.el,
      this.countdown,
    );

    const dpr = Math.min(2, window.devicePixelRatio || 1);
    this.greetingCanvas.width = Math.round(EXPANDED_W * dpr);
    this.greetingCanvas.height = Math.round(150 * dpr);
    this.greetingCanvas.style.width = `${EXPANDED_W}px`;
    this.greetingCanvas.style.height = "150px";

    // A sibling of the island rather than a child of it: the island clips its
    // own content and these sit outside it. They take their place from the
    // island's animated size, so one spring moves the shape and the ring
    // together — which is what makes them read as one object instead of two
    // that happen to agree.
    this.ringEl = h("div", { id: "edge-ring" });

    // The zones a carry lights up — IslandDropZonesView. Under the island,
    // which is carried over them, and drawn only for the length of a carry.
    this.zonesEl = h("div", { id: "drop-zones" });
    this.landingEl = document.createElementNS(SVG_NS, "svg");
    this.landingEl.id = "drop-landing";
    this.landingPath = document.createElementNS(SVG_NS, "path");
    this.landingEl.append(this.landingPath);

    // A docked tab's handle: a quarter arc from the bezel under the tab round
    // to its inner corner — IslandDockHandle. The band it sits in catches the
    // press that pulls the tab along its edge, or away from it.
    const arc = document.createElementNS(SVG_NS, "svg");
    this.handlePath = document.createElementNS(SVG_NS, "path");
    arc.append(this.handlePath);
    this.handleEl = h("div", { id: "dock-handle" });
    this.handleEl.append(arc);

    // The docked tab's column and the card its "+" opens: siblings of the
    // island, like the ring, so the tab's outline clips nothing of them.
    this.tabSlotsEl = h("div", { id: "tab-slots" });
    this.pickerEl = h("div", { id: "tab-picker" });

    SendGlow.onReact = (sent) => {
      this.engine.react(sent);
      this.ensureRunning();
    };

    // It shines past the island's edge, which the small windows end at.
    TimerLight.onSwitch = () => this.updateWindowCollapsed();
    NewYear.onSwitch = (on) => {
      // One light at a time around the island.
      this.timeLight.el.style.visibility = on ? "hidden" : "";
      this.updateWindowCollapsed();
      this.dirty = true;
      this.ensureRunning();
    };

    this.root.append(this.wakeStrip, this.zonesEl, this.landingEl, this.twinLayer.el, this.timeLight.el,
                     this.yearLight.sky, this.yearLight.el,
                     this.glow.halo, this.tourLight.halo, this.ringEl, this.handleEl, this.islandEl,
                     this.tabSlotsEl, this.pickerEl, this.twinLayer.over, this.tourStage.el);
    // Before the first paint: boot() has not answered yet, so this is the
    // default until applySettings() says otherwise a moment later.
    this.applyPosition(this.position);
  }

  // ── FSM ─────────────────────────────────────────────────────────────────────

  private wireFsm() {
    this.fsm.notificationHoldDelay = State.settings.autoCloseInterval;
    this.fsm.onTransition = (from, to) => {
      switch (to) {
        case "hidden":
          this.setMode("hidden");
          break;
        case "petit":
          if (from === "coucou") this.greeting.interrupt();
          else if (from === "hidden" && !this.silentNextReveal) Sound.play("peek");
          this.silentNextReveal = false;
          this.setMode("compact");
          if (from === "coucou") State.view = State.defaultView();
          // `fsm.pointerInside`, never `wasInIsland`: this runs synchronously
          // inside the transition, and `wasInIsland` is only updated at the end
          // of the poll tick — so during a hover-open it still reads false and
          // this would schedule a collapse under a pointer that never moved.
          if (!this.fsm.pointerInside) this.fsm.mouseLeft();
          // A card that waited for the greeting. It goes out after the canvas
          // has folded — delivered any sooner it would be fighting the collapse
          // animation for the same island.
          if (from === "coucou" && this.pendingAlertView != null) {
            const pending = this.pendingAlertView;
            this.pendingAlertView = null;
            window.setTimeout(() => this.alert(pending), GREETING_COLLAPSE_MS);
          }
          break;
        case "home":
          // No leave-collapse here. An island opened with nobody on it folds
          // away on the hold `forceHome()` armed, which is the whole point of
          // the hold; scheduling the 0.12 s grace as well closed it instantly.
          // The year's card opens out of the resting island by itself: with
          // Home put up first, its first words showed for a few frames.
          this.expand(this.yearOpens ? "newYear" : this.landingView());
          break;
        case "coucou":
          // In season, the Christmas music starts with the hello — with or
          // without a character to say it. Once per run, and only with its
          // setting on; the player checks both.
          ChristmasMusic.startWithGreeting();
          // The greeting is nothing but Mochi saying hello, so with the
          // characters off there is no hello to play. Report it finished
          // instead of expanding onto an empty island: the machine then folds
          // to `petit` on its own timer, exactly as it would have once the
          // animation ended.
          if (State.settings.hideCharacters) {
            this.fsm.greetComplete();
          } else {
            this.expand("greeting");
            this.greeting.start(this.greetingLine());
          }
          break;
      }
      State.notify();
    };
  }

  /**
   * "Good afternoon, Ana!" — the line under Mochi as it says hello, in the
   * island's language. The name typed under Your name, or else the account's
   * first name, or else no name at all; the hour decides the rest.
   */
  private greetingLine(): string {
    const name = greetingName(State.settings.userName, State.accountName);
    const keys = GREETING_KEYS[dayPeriod(new Date().getHours())];
    return name ? t(keys.named, name) : t(keys.bare);
  }

  /**
   * Everything the island listens to once it is running, without the hello.
   *
   * Once per run. `launch()` comes back through here every time the greeting
   * plays — after the welcome, and again after "Show the welcome again…" —
   * and the store and the timer would otherwise call it twice, then three
   * times. On its own while the welcome is up, so the island is alive
   * underneath it even though it has not said hello yet.
   */
  start() {
    if (this.started) return;
    this.started = true;
    // A focus or break ran out: open on the timer so the end is visible, not
    // just audible. `alert` gives it the same hold every notification gets.
    FocusTimer.onFinished = () => Guard.later(() => this.alert("timer"));
    // Starting, pausing or stopping repaints. The seconds in between are the
    // card's and the badge's own.
    let rang = false;
    FocusTimer.subscribe(() => {
      const ringing = this.alarmRings;
      if (rang && !ringing) this.alarmOver();
      rang = ringing;
      this.dirty = true;
      this.ensureRunning();
    });
    // A glass logged, the day turned, a reminder came due: repaint, and let
    // Mochi answer a glass the way he answers a file — happy for an ordinary
    // one, proud for the one that reaches the goal, for as long as the
    // celebration runs. Compared against what was last seen rather than taken
    // from the store as events, because the store only says "something changed".
    // The updater said something: a version found, a percent downloaded.
    Updates.subscribe(() => {
      this.dirty = true;
      this.ensureRunning();
    });
    // A notice said something else, or was answered: the card is as tall as its
    // words, so it is sized again with them. Whether it still holds the island
    // is told at once, since closing it is the next thing asked.
    Jarvis.subscribe(() => {
      this.fsm.heldOpen = this.holdsOpen();
      if (State.mode === "expanded" && State.view === "jarvis" && !this.away) {
        const { h } = this.targetSize();
        if (h !== this.jarvisHeight) this.animateGeometry(h < this.jarvisHeight);
        this.jarvisHeight = h;
      }
      this.dirty = true;
      this.ensureRunning();
    });
    let pulse = Hydration.pulse;
    let celebrating = Hydration.celebrating;
    Hydration.subscribe(() => {
      if (Hydration.celebrating && !celebrating) this.emote("proud", 2.6);
      else if (Hydration.pulse !== pulse && !Hydration.celebrating) this.emote("happy");
      pulse = Hydration.pulse;
      celebrating = Hydration.celebrating;
      this.dirty = true;
      this.ensureRunning();
    });
  }

  /** How tall the Jarvis card was last asked to be. */
  private jarvisHeight = 0;

  /** Starts the island if it has not been yet, and plays the launch greeting. */
  launch() {
    this.start();
    this.fsm.launch();
  }

  /**
   * Where the island opens when nothing asked for a view: the reminder, while
   * one is still waiting for an answer, and otherwise what it always was. An
   * approval or a question never comes through here — those pin the island on
   * their own card — so water only ever takes the place of Home.
   */
  private restingView(): IslandViewName {
    // An alarm nobody has answered, unless there is an approval to give.
    if (FocusTimer.isRinging && !State.pendingApproval) return "timer";
    if (Hydration.enabled && Hydration.awaiting) return "sip";
    // So is a new version nobody has said Later to — `defaultView()` on the Mac.
    if (Updates.awaitsAnswer) return "update";
    // And what the last one brought, until it is seen or said "Not now" to.
    if (WhatsNew.awaiting) return "news";
    // And a card of Jarvis's nobody has closed.
    if (Jarvis.awaits) return "jarvis";
    return State.defaultView();
  }

  /**
   * Where the closed island opens. On the countdown, the timer: pointing at
   * the time left is asking about it. Anywhere else, where it always has.
   */
  private landingView(): IslandViewName {
    return !State.pendingApproval && FocusTimer.isEngaged && this.pointerOnCountdown() ? "timer" : this.restingView();
  }

  /** Over the right-hand end of the closed bar, where the time left is. */
  private pointerOnCountdown(): boolean {
    if (State.mode !== "compact" || this.form() !== "bar") return false;
    const rect = this.islandRect(), end = rect.x + rect.w;
    return State.mouse.x > end - BADGE_REACH && State.mouse.x < end + ENTER_MARGIN;
  }

  /** The timer is the card on screen: its tab, or Home when Home is it. */
  private get showsTimer(): boolean {
    return State.mode === "expanded"
      && (State.view === "timer" || (State.view === "overview" && State.settings.homeContent === "timer"));
  }

  /** The turn of the year has the card, all of it: no tabs over it, and no discs on its border. */
  private get showsYear(): boolean {
    return State.mode === "expanded" && State.view === "newYear";
  }

  /** The discs on the border: with a card open, and not on the one that has nothing to press. */
  private get ringShown(): boolean {
    return State.mode === "expanded" && State.view !== "newYear";
  }

  /**
   * Somebody has the cursor in a field of the card, or words in one, or a chat
   * going: what can wait does not take it from them — the Mac's `isWriting` and
   * `chatHoldsIsland`. Not a reason to stay open, which is `holdsOpen`.
   */
  private get isWriting(): boolean {
    if (State.mode !== "expanded") return false;
    if (State.isComposing || (State.view === "prompt" && State.chatHistory.length > 0)) return true;
    const field = "textarea, input:not([type]), input[type=text], input[type=search], [contenteditable]";
    if (document.activeElement?.matches(field) && this.contentEl.contains(document.activeElement)) return true;
    return [...this.viewsEl.querySelectorAll<HTMLElement>(".view.on")].some((view) =>
      [...view.querySelectorAll<HTMLInputElement>(field)].some((f) => (f.value ?? f.textContent ?? "") !== ""));
  }

  /** Its card is opening. */
  private yearOpens = false;
  /** What the turn of the year asks of the island — `NewYear.start` in main.ts. */
  readonly yearHost: NewYearHost = {
    busy: () => {
      const open = State.mode === "expanded";
      // A Jarvis card that stays until he closes it can be up all evening, and
      // `Jarvis` puts it back once this one has gone.
      const rests = open && State.view === "jarvis" && Jarvis.rests;
      return {
        held: !State.settings.enabled || this.fsm.state === "coucou" || this.tour != null || Guard.up
          || this.carry != null || this.lifting != null || this.pressing || this.isWriting || this.pickerOpen || State.isPinned || this.viewHoldsIslandOpen || this.holdsOpen(rests)
          || State.fileDragOver || (open && UPLOAD_VIEWS.has(State.view)),
        asks: State.pendingApproval != null || FocusTimer.isRinging
          || (open && (State.view === "approval" || State.view === "question")),
        card: (open && !(rests && !this.fsm.pointerInside)) || this.pendingAlertView != null,
        news: (open && State.view === "news") || this.pendingAlertView === "news",
      };
    },
    isUp: () => this.showsYear,
    open: () => {
      // The machine opens the island on Home first, with the sound of it.
      this.yearOpens = true;
      this.alert("newYear");
      this.yearOpens = false;
    },
    over: () => this.yearOver(),
    stage: (grown) => {
      const edge = squareEdge(this.anchorGeom) ?? "none", w = EXPANDED_W;
      const seat = (h: number): Seat => {
        const { x, y } = this.origin(w, h);
        const line = lightLine({ width: w, height: h, corner: EXPANDED_CORNER, edge }, { x: -x, y: -y, w: PANEL_W, h: PANEL_H });
        return { card: { x, y, w, h }, line: { ...line, points: line.points.map((p) => ({ x: p.x + x, y: p.y + y })) } };
      };
      return {
        area: intersect({ x: 0, y: 0, w: PANEL_W, h: PANEL_H }, this.workInWindow()), edge,
        seat: seat(CARD_H), grown: grown == null ? null : seat(grown),
      };
    },
  };

  /** The year has had its time: its card goes, unless somebody is on it, and what waited behind it comes up. */
  private yearOver() {
    // Cut short by an alarm, that one's end brings up what waits. By an
    // approval, nothing lands on it: what waited has its badge.
    if (this.alarmRings) return;
    if (State.isPinned) this.pendingAlertView = null;
    this.alarmOver();
    if (this.showsYear && this.fsm.state === "home" && !this.fsm.pointerInside) this.fsm.mouseLeft();
  }

  /** The timer ran out less than a minute ago, and nobody has answered it. */
  private get alarmRings(): boolean {
    return FocusTimer.alarm?.fresh === true;
  }

  /**
   * An alarm was answered, or has rung for its minute: its card stops being
   * held, and whatever waited behind it comes up. A moment later, so a card
   * closed by its X is seen to close first.
   */
  private alarmOver() {
    this.fsm.heldOpen = this.holdsOpen();
    if (this.showsTimer && this.fsm.state === "home" && !this.fsm.pointerInside) this.fsm.mouseLeft();
    if (this.pendingAlertView == null) return;
    window.setTimeout(() => {
      const view = this.pendingAlertView;
      this.pendingAlertView = null;
      if (view === "approval") {
        // Answered in the terminal, or timed out, while its card waited.
        if (!State.pendingApproval) return;
        State.isPinned = true;
      }
      if (view) this.alert(view);
    }, 400);
  }

  /**
   * Putting the alarm's card away is an answer to it, the same as its Stop: a
   * sound that went on behind a closed island would have nothing on screen to
   * end it.
   */
  private answerAlarm() {
    if (this.showsTimer && FocusTimer.isRinging) FocusTimer.stop();
  }

  private toggleSound() {
    const on = !State.settings.soundEnabled;
    State.settings.soundEnabled = on;
    Sound.setEnabled(on);
    // The speaker in the header is in reach while an alarm rings, and pressing
    // it means this one too.
    if (!on) FocusTimer.mute();
    void Bridge.saveSettings(State.settings);
    State.notify();
  }

  // ── Mode / view ─────────────────────────────────────────────────────────────

  private setMode(mode: IslandMode) {
    const prev = State.mode;
    if (mode === prev) return;
    // The card as it stands, for its contents to keep while they go. A screen
    // has its page taken off first, and the greeting and the drop are drawn on
    // canvases of their own.
    const closing = prev === "expanded" && State.view !== "greeting" && !isScreen(State.view)
      && !this.uploadActive ? this.targetSize() : null;
    State.mode = mode;
    // Nothing keeps a page behind a folded island. Every screen, not only the
    // site: a folded island still saying `webchat` would go on holding itself
    // open while showing nothing at all. Before anything is animated, so the
    // island shrinks once rather than twice.
    if (modeOrder(mode) < modeOrder(prev) && isScreen(State.view)) {
      State.view = State.defaultView();
    }
    this.syncSnow();
    if (mode === "expanded") {
      // The turn of the year makes no sound, coming or going.
      if (!this.yearOpens) Sound.play("open");
      this.picker.hide();
    }
    if (prev === "expanded") {
      if (State.view !== "newYear") Sound.play("close");
      SendGlow.cardClosed();
      State.isPinned = false;
      State.replyEmojisOpen = false;
      ReplyAttachments.forgetLoneNotice();
      // The words go with the card they were on.
      this.draftHeld = false;
      void Bridge.focusWindow(false);
      // The pages lie over the island's cards, so they go before it starts to
      // fold. Here rather than in `collapse()` because this covers every route
      // out of expanded.
      this.pages.hideAll();
      // "Logged", "back in 30 min": said, and over once the card has folded.
      Hydration.clearPrompt();
      Jarvis.islandFolded();
      // A card that folded before the pointer reached it is not waiting for it
      // any more: the resting tab's own hover takes over.
      this.hoverGate.folded();
    }
    this.screenChanged();
    if (mode !== "expanded") {
      // The island went, so the click that opened it is spent. The ring only
      // exists while the island is open, which is what bounds the memory now
      // that no clock does: the next click on that pill is a first click.
      this.lastPillClick = null;
      this.engine.resetMorph();
      // Nothing can be seen of the sequence once the island is shut, and leaving
      // it running would keep the frame loop awake — the island must cost
      // nothing while hidden.
      UploadSeq.deactivate();
    }
    this.updateWindowCollapsed();
    const now = performance.now();
    const onTab = this.form() === "tab" && !this.away;
    this.tabMotionUntil = onTab ? now + TAB_MORPH_MS : 0;
    if (closing && State.view === "newYear") {
      this.cardFold = { size: closing, tab: true, until: now + TAB_MORPH_MS, gone: now + (reducedMotion() ? 0 : YEAR_FADE_OUT_MS) };
    } else if (closing) {
      this.cardFold = { size: closing, tab: onTab, until: now + (onTab ? TAB_MORPH_MS : CONTENT_HOLD_MS) };
    } else if (mode === "expanded") {
      // The year's own card is drawn to the size it has got to.
      this.cardFold = onTab && State.view !== "greeting" && !this.yearOpens
        ? { size: null, tab: true, until: now + TAB_MORPH_MS } : null;
    } else if (prev === "expanded") {
      this.cardFold = null;
    }
    this.animateGeometry(modeOrder(mode) < modeOrder(prev));
    // Back from a card, the tab's column waits until the card is most of the
    // way to being a tab again — in at once, its buttons sat on a wide black
    // card (IslandRootView's `foldingCard` transition). And as one opens it
    // goes first, rather than being there and then not.
    this.islandEl.classList.toggle("into-tab", onTab && prev === "expanded" && mode === "compact");
    if (onTab && prev === "expanded" && mode === "compact") this.fadeInTabSlots();
    else if (onTab && prev === "compact" && mode === "expanded") this.fadeOutTabSlots(now);
    State.notify();
  }

  private fadeOutTabSlots(now: number) {
    this.tabLeavingUntil = now + TAB_CONTENT_LEAVE_MS;
    this.tabSlotsEl.style.transition = `opacity ${TAB_CONTENT_LEAVE_MS}ms ease-out`;
    this.tabSlotsEl.style.opacity = "0";
  }

  private fadeInTabSlots() {
    this.tabLeavingUntil = 0;
    const el = this.tabSlotsEl;
    el.style.transition = "none";
    el.style.opacity = "0";
    void el.offsetWidth;
    el.style.transition = `opacity ${TAB_CONTENT_FADE_MS}ms ease-out ${TAB_CONTENT_DELAY_MS}ms`;
    el.style.opacity = "1";
  }

  /** True while the drop sequence owns the island body. */
  private get uploadActive(): boolean {
    return State.mode === "expanded" && UploadSeq.isActive && UPLOAD_VIEWS.has(State.view);
  }

  /**
   * The characters are off, and this is one of the places that loses one.
   *
   * Two keep theirs and so are excluded here: the drop, where Mochi *is* the
   * progress, and the compact bar, where he is the only thing on it.
   */
  private get charactersOff(): boolean {
    return State.settings.hideCharacters
      && State.mode === "expanded"
      && !UPLOAD_VIEWS.has(State.view);
  }

  /** Navigating out of the drop flow ends the sequence, as on macOS. */
  private stopSequenceIfLeaving(view: IslandViewName) {
    if (UploadSeq.isActive && !UPLOAD_VIEWS.has(view)) UploadSeq.deactivate();
  }

  expand(view: IslandViewName) {
    // Nothing opens out of the hand that is carrying it: it is delivered when
    // the island lands.
    if (this.away) {
      this.pendingCarryView = view;
      return;
    }
    this.stopSequenceIfLeaving(view);
    if (view !== State.view) State.replyEmojisOpen = false;
    State.view = view;
    if (State.mode !== "expanded") this.setMode("expanded");
    else this.animateGeometry(false);
    this.screenChanged();
    State.lastActivity = performance.now();
    this.homeCollapseAt = null;
    State.notify();
  }

  setView(view: IslandViewName) {
    if (this.away) {
      this.pendingCarryView = view;
      return;
    }
    this.stopSequenceIfLeaving(view);
    if (State.mode !== "expanded") {
      this.fsm.forceHome();
      State.view = view;
      this.screenChanged();
      this.animateGeometry(false);
      State.notify();
      return;
    }
    // A tab pressed again keeps its view. A screen in particular: going round
    // the motion again would take the page off it and put it back.
    if (view === State.view && isScreen(view)) return;
    // Through `targetSize` rather than the table, because a message card is
    // not its table height: a long one shrinking back to the overview would
    // otherwise animate as though it were growing.
    const before = this.targetSize().h;
    if (view !== State.view) State.replyEmojisOpen = false;
    State.view = view;
    // Before the motion starts, so a page leaving is off the card before the
    // card moves.
    this.screenChanged();
    State.lastActivity = performance.now();
    this.animateGeometry(this.targetSize().h < before);
    State.notify();
  }

  /**
   * True while what is on the island is a screen rather than a card —
   * `AppState.viewHoldsIslandOpen`.
   *
   * A card is something that happened: it arrives, it is read, it folds away
   * on its own. A screen is somewhere the user went, so nothing but the user
   * may take it away — no timer, no pointer leaving, no alert landing on it.
   * `closeScreen()` is the way out. Only while the island is open: a view left
   * behind by a fold must not hold a closed island.
   */
  get viewHoldsIslandOpen(): boolean {
    return State.mode === "expanded" && isScreen(State.view);
  }

  /** Everything that can hold the island open — `fsm.isHeldOpen` on the Mac,
   *  and its `isInUse` with `overJarvis`. */
  private holdsOpen(overJarvis = false): boolean {
    // Staged files and an open picker hold the card for the same reason a
    // half-written sentence does. The picker is the sharper case: it takes
    // focus, so the field lets go the instant it opens, and without the other
    // two the card would fold away behind it. Recording belongs here for the
    // picker's reason exactly: the microphone is a click, not a focus, so
    // nothing else holds the card while someone talks into it. Listening to a
    // voice message, for the same reason: a click, not a focus, and the card
    // folding would cut it off. And a screen, which is somewhere the user went.
    //
    // Writing to somebody is held by the words instead (`holdsCard`).
    return holdsCard(State.isComposing, this.draftHeld, this.fieldHeld) || State.pickingFile
      || State.replyAttachments.length > 0
      // A file over the card, which is about to be let go on it.
      || State.replyDragOver
      || State.recordingSince !== null
      || VoicePlayer.busy()
      // A message on its way, and the moment it is seen to have gone or not.
      || SendGlow.holdsCard() || SendGlow.holdsHome()
      // An alarm, for the minute it rings: the way to stop it is on this card.
      || (this.showsTimer && this.alarmRings)
      // A Jarvis card he pinned, or one still waiting for its answer.
      || (!overJarvis && State.mode === "expanded" && State.view === "jarvis" && Jarvis.holdsIsland)
      // The turn of the year, until it is over.
      || (this.showsYear && NewYear.holdsCard)
      || this.viewHoldsIslandOpen;
  }

  /**
   * The island is open on a view that has the keyboard while it is up: the
   * chat, whose field takes it as it appears, or a screen, whose page does.
   * A field let go on the way to one of these hands nothing back — the Mac's
   * panel stays key from a card to the chat, ChatGPT or the site, and only
   * a fold or Escape resigns it (`collapse`, the Escape monitor). Handing it
   * back here would send it to the app the user came from and have the page
   * take it straight back, or, for the site, give it away with the island
   * still in use.
   */
  private get viewKeepsKeyboard(): boolean {
    return State.mode === "expanded" && (State.view === "prompt" || isScreen(State.view));
  }

  /**
   * The reply field let go of the caret: the keyboard goes back to where the
   * user was, unless the island has somewhere else to keep it.
   *
   * Not at once. A press elsewhere in the island takes the caret on its way
   * down, before the click has done anything — a tab above all, since
   * Chromium focuses a button as it is pressed — so this waits for the press
   * to be over and the click to have run, and then asks what it left: a view
   * that keeps the keyboard, or a field with the caret again, keeps it.
   *
   * A field with the caret in a document that has the keyboard, that is. The
   * window losing the keyboard — Alt+Tab, a click in another app — blurs the
   * field and leaves it the active element all the same, and nothing is typed
   * into it then. Kept, the island stayed a window a click activates: the
   * next click on any of its controls took the keyboard from the app the user
   * went to, and Chromium put the caret back in the field, pinning its card.
   */
  private letFieldGo() {
    this.afterPress(() => {
      if (this.viewKeepsKeyboard) return;
      const focused = document.activeElement;
      if (document.hasFocus()
          && (focused instanceof HTMLInputElement || focused instanceof HTMLTextAreaElement)
          && this.viewsEl.contains(focused)) return;
      void Bridge.focusWindow(false);
    });
  }

  /** `then` once no press is down in this window — now, if none is. */
  private afterPress(then: () => void) {
    if (this.pressing) this.afterPressQueue.push(then);
    else then();
  }

  /**
   * The caret goes with the view it was in, whatever comes next.
   *
   * A view that is not on is only transparent, so a field in one keeps the
   * caret, and the island keeps the keyboard from card to card: what is typed
   * on the view that replaced it went into a field nobody could see — Enter
   * sending its draft, Escape, which the chat and the reply field keep to
   * themselves, never reaching the island. A click on a tab has taken the
   * caret already, on its way down; a card put up over a field — an approval,
   * a timer running out — has not. On the Mac the field goes with its view.
   *
   * The reply field lets go as it always does when it loses the caret, of its
   * hold and of the keyboard, except that the card in its place keeps its own
   * terms (`fieldLeftWithView`).
   */
  private dropCaret(view: IslandViewName) {
    const focused = document.activeElement;
    if (!(focused instanceof HTMLElement) || !this.views.get(view)?.el.contains(focused)) return;
    this.fieldLeftWithView = true;
    try {
      focused.blur();
    } finally {
      this.fieldLeftWithView = false;
    }
  }

  /**
   * The view or the mode changed: the page goes with a screen that is leaving,
   * and a screen coming on holds the island open from now on.
   */
  private screenChanged() {
    this.screenView = State.view;
    this.pages.sync(State.mode === "expanded" ? pageForView(State.view) : null);
    this.fsm.heldOpen = this.holdsOpen();
    if (this.viewHoldsIslandOpen) {
      // Whatever was counting down — a notification's hold, the pointer's
      // leave — is not the user asking to leave.
      this.fsm.cancelTimers();
      this.homeCollapseAt = null;
    }
  }

  /**
   * Puts the screen on the island away — the site, ChatGPT. `collapse()` cannot:
   * a screen holds the island open, which is exactly what that refuses to
   * override.
   *
   * Back to the resting bar, from where it folds on the same terms as any other
   * view. Unless something is waiting to be answered: an approval that arrived
   * while the page had the island was deliberately not shown then, and folding
   * now would bury it, so its card takes the screen's place instead.
   */
  closeScreen() {
    if (State.mode !== "expanded" || !isScreen(State.view)) return;
    this.pages.hideAll();
    if (State.pendingApproval) {
      this.fsm.pinned = State.isPinned;
      this.expand("approval");
      return;
    }
    // The same for an alarm nobody has answered.
    if (FocusTimer.isRinging) {
      this.expand("timer");
      return;
    }
    this.fsm.forcePetit();
    // The machine was not where it thought it was; the island still folds.
    if (State.mode === "expanded") this.setMode("compact");
  }

  /**
   * The header's X and the close shortcut: the user asked for the island to go,
   * now. A screen goes the way its own X takes it.
   */
  dismiss() {
    if (State.mode !== "expanded") return;
    if (this.viewHoldsIslandOpen) {
      this.closeScreen();
      return;
    }
    this.answerAlarm();
    // The X is the one way out of a pinned Jarvis card.
    if (State.view === "jarvis") Jarvis.close();
    this.collapse();
  }

  /**
   * `NOTCHY_SMOKE_VIEW` in a debug build: open a view the way its own control
   * would — ChatGPT as its tab does, the site as its tab and its disc do.
   * ChatGPT whatever the chat tab is set to: the run is there to look at it.
   */
  openForSmoke(name: string) {
    const view = name === "site" ? "web" : name;
    if (!(view in VIEW_LAYOUTS)) return;
    void Bridge.log(`smoke: opening ${view}`);
    // Nothing can be pressed while the greeting plays, so it waits for the
    // greeting the way a card does, and opens once the island has settled.
    if (this.fsm.state === "coucou") {
      this.alert(view as IslandViewName);
      return;
    }
    this.setView(view as IslandViewName);
  }

  collapse() {
    // Whatever list was open is finished with. Without this, the next message
    // to arrive would be answered back into a stale one.
    State.closeMessageList();
    SendGlow.release();
    State.isPinned = false;
    this.fsm.pinned = false;
    // Drive the state machine rather than the mode: setting the mode behind its
    // back left it thinking the island was still open, and a click on the compact
    // island then did nothing — the island could never be reopened.
    this.fsm.forcePetit();
  }

  /**
   * Alert from the hook server: open on this view and hold it open for the
   * auto-close interval, then fold away on its own. Pinned alerts — one waiting
   * on an answer — never auto-close.
   *
   * Safe to call again while one is already up: `notify()` replaces the running
   * hold rather than adding a second one.
   */
  alert(view: IslandViewName) {
    // Never over a screen. A card arriving there replaced the page somebody
    // was working in, and then folded the island on its own hold. Nothing is
    // lost by waiting: the callers have already played the sound, the pill
    // carries the badge, and a pending approval is what `closeScreen()` hands
    // over on the way out.
    if (this.viewHoldsIslandOpen) return;
    // In the hand, the island waits to be put down; the card is delivered
    // when it lands.
    if (this.away) {
      this.pendingCarryView = view;
      return;
    }
    // An alarm is ringing and its Stop is on screen: nothing takes its place
    // until it has been answered, or its minute is over. Then an approval goes
    // first.
    if (this.alarmRings) {
      if (view === "timer" && State.pendingApproval) this.pendingAlertView = "approval";
      if (view !== "timer" && this.showsTimer) {
        if (this.pendingAlertView !== "approval") this.pendingAlertView = view;
        return;
      }
    }
    // The turn of the year is over in twenty seconds, and what only tells
    // something waits for it. What asks something does not.
    if (view !== "newYear" && this.showsYear && NewYear.holdsCard && !State.isPinned
        && view !== "approval" && view !== "question" && view !== "timer") {
      this.pendingAlertView = view;
      return;
    }
    // The greeting plays to the end. A card arriving mid-animation used to
    // replace it on the spot — `expand()` below swaps the island's view out
    // from under it — so it waits for the island to settle instead. The
    // `coucou` → `petit` arm of `wireFsm` delivers it.
    if (this.fsm.state === "coucou") {
      this.pendingAlertView = view;
      return;
    }
    this.fsm.pinned = State.isPinned;
    // The user's setting, read fresh: a card is held for as long as the field
    // in Settings says, not for whatever the machine was last told.
    // Jarvis's notices have a hold of their own, in their own tab, and an
    // invitation is not read in four seconds.
    this.fsm.notificationHoldDelay = view === "jarvis" ? Jarvis.holdSeconds
      : view === "news" ? Math.max(State.settings.autoCloseInterval, NEWS_HOLD_S)
      : view === "newYear" ? 1
      : State.settings.autoCloseInterval;
    this.fsm.forceHome();
    this.expand(view);
    // expand() clears the countdown; re-arm it to mirror the FSM's hold. An
    // alarm's card outstays the hold, for as long as it rings.
    if (this.fsm.holdRunning && !this.fsm.heldOpen && view !== "newYear") {
      this.homeCollapseAt = performance.now() + this.fsm.holdDurationMs;
    }
  }

  /**
   * "See what's new in this version", from Settings or from the icon by the
   * clock: the card again, whatever was answered to it before —
   * `AppDelegate.showWhatsNew`. Not over a walkthrough already running.
   */
  showNews() {
    if (!WhatsNew.has || !State.settings.enabled || this.tour) return;
    if (this.viewHoldsIslandOpen) this.closeScreen();
    Sound.play("proud");
    this.alert("news");
  }

  /** "Show me": the card folds, and the walkthrough starts on the island at rest. */
  private acceptTour() {
    WhatsNew.settle();
    this.collapse();
    window.setTimeout(() => this.startTour(), TOUR_AFTER_CARD_MS);
  }

  /**
   * Brings the island up from hidden. `silent` is the Mac's `silentNextReveal`,
   * which `musicReveal` sets: playback starting brings the bar up without the
   * peek a notification makes.
   */
  reveal(opts: { silent?: boolean } = {}) {
    this.silentNextReveal = opts.silent === true;
    this.fsm.reveal();
    // Only ever about this one reveal: a machine that did not move (already
    // up) must not leave it set for the next real notification.
    this.silentNextReveal = false;
  }

  /** The next hidden → petit plays no peek — `reveal({ silent: true })`. */
  private silentNextReveal = false;

  /** An alert stopped waiting for an answer: let the island auto-close again. */
  dropPin() {
    this.fsm.pinned = false;
  }

  // ── File drop ───────────────────────────────────────────────────────────────

  private onDragDrop(e: { type: string; paths?: string[] }) {
    if (e.type !== "over") void Bridge.log(`drag ${e.type} ${e.paths?.length ?? 0} file(s)`);
    if (State.paused) return;
    // Over a screen the island's own drop stands down, as the Mac's drop view
    // does for ChatGPT: a file let go on the page is the page's to take, and
    // one let go on the row above it has nowhere to go — the bin would be a
    // card, and no card replaces a screen. A leave still tidies up after a
    // drag that started before the screen came up.
    if (this.viewHoldsIslandOpen && e.type !== "leave") return;
    switch (e.type) {
      case "enter":
      case "over": {
        // A reply box that can take the file catches it instead: no bin morph,
        // no view switch, because the card being written in must stay put.
        if (ReplyAttachments.replyIsCatching()) {
          if (State.replyDragOver) return;
          State.replyDragOver = true;
          State.notify();
          return;
        }
        if (State.fileDragOver) return;
        State.fileDragOver = true;
        this.engine.animateMorph(1);
        // enterZone must run before the island expands, so the sequence is
        // already active by the time the view becomes `upload`.
        UploadSeq.enterZone(State.mouseInIsland.x, State.mouseInIsland.y);
        this.alert("upload");
        break;
      }
      case "leave": {
        if (State.replyDragOver) {
          State.replyDragOver = false;
          State.notify();
          return;
        }
        if (!State.fileDragOver) return;
        State.fileDragOver = false;
        this.engine.animateMorph(0);
        // The island deliberately stays open: the drag session is still alive.
        UploadSeq.exitZone();
        State.notify();
        break;
      }
      case "drop": {
        const paths = e.paths ?? [];
        if (State.replyDragOver || ReplyAttachments.replyIsCatching()) {
          State.replyDragOver = false;
          State.fileDragOver = false;
          void ReplyAttachments.attachPaths(paths);
          State.notify();
          return;
        }
        State.fileDragOver = false;
        const path = paths[0];
        if (!path) {
          this.engine.animateMorph(0);
          this.setView(State.defaultView());
          return;
        }
        // All of them are copied and counted; the flow still asks its question
        // about the first, the way the Mac does.
        this.swallow(path, paths);
        break;
      }
    }
  }

  /**
   * Mochi eats the file. Nothing here waits on the file system: the copy into
   * the inbox runs in the background and swaps the path in when it lands, so a
   * slow disk can never stall the animation — same as FileDropHandler on macOS.
   */
  private swallow(path: string, all: string[] = [path]) {
    const name = path.split(/[\\/]/).pop() || "file";
    State.droppedFile = { name, path };
    // `droppedFile` stays the first of them, because everything downstream —
    // the prompt's context pill, the canvas icon — asks one question about one
    // file. What the extra files change is the label and what lands in the
    // inbox, which is what SPEC.md §Files means by "3 fichiers".
    State.droppedFiles = all.map((p) => ({
      name: p.split(/[\\/]/).pop() || "file",
      path: p,
    }));
    State.promptContext = { kind: "file", name, path };
    State.chatHistory = [];
    void Bridge.chatReset();

    UploadSeq.performDrop(State.uploadDuration);
    this.uploadTens = 0;
    this.uploadDone = false;

    this.engine.gulp();
    Sound.play("approve");
    this.emote("happy");
    this.engine.animateMorph(0);

    State.uploadProgress = 0;
    this.setView("uploading");
    this.ensureRunning();

    void Promise.all(all.map((p) => Bridge.ingestFile(p)))
      .then((files) => {
        const first = files[0]!;
        State.droppedFile = { name: first.name, path: first.path };
        State.droppedFiles = files.map((f) => ({ name: f.name, path: f.path }));
        State.promptContext = { kind: "file", name: first.name, path: first.path };
        State.notify();
      })
      .catch((err) => {
        UploadSeq.deactivate();
        State.noteMessage = String(err).replace(/^Error:\s*/, "");
        this.engine.animateMorph(0);
        Sound.play("error");
        // A screen the user went to while the file was being copied stays: no
        // card replaces one. The sound has said it, as it does for an alert.
        if (this.viewHoldsIslandOpen) return;
        this.setView("note");
        // Its own note, still on screen. Anything the user has moved to since
        // — a tab, a screen, a folded island — is theirs, and a fold left
        // alone: `setView` on a closed island opens it.
        window.setTimeout(() => {
          if (State.mode === "expanded" && State.view === "note") this.setView(State.defaultView());
        }, 2400);
      });
  }

  /**
   * Sounds and view changes hung off the canvas timeline: a `tick` every 10 %,
   * the ✓ chime when the bar completes, then `choose` once Mochi has grown back.
   */
  private stepSequence() {
    const since = UploadSeq.sinceDrop();
    if (since == null) return;
    const dur = State.uploadDuration;
    const p = Math.max(0, Math.min(1, (since - PRE_PROGRESS) / dur));

    const tens = Math.floor(p * 10);
    if (tens > this.uploadTens && tens < 10) {
      this.uploadTens = tens;
      Sound.play("tick");
    }

    if (!this.uploadDone && since >= PRE_PROGRESS + dur) {
      this.uploadDone = true;
      Sound.play("approve");
      this.emote("happy");
    }
    // The extra second is the grow-back, after which the choose card is up.
    if (since >= PRE_PROGRESS + dur + 1 && State.view === "uploading") {
      this.setView("choose");
    }
  }

  // ── Geometry ────────────────────────────────────────────────────────────────

  /** The mode the island draws as — see `drawModeFor` in core/fold.ts. */
  private drawMode(): IslandMode {
    return drawModeFor(State.mode, this.anchorGeom.hug, this.anchorGeom.dock != null);
  }

  /**
   * What the resting island looks like: the bar, or the tab it stands up into
   * against a side — and while it is carried, whichever it would land as.
   */
  private form(): Form {
    return this.held ? this.held.form : formOf(this.anchorGeom);
  }

  /** The island off its spot: in a hand, or on its way out of one. Not at rest on the walkthrough's surface. */
  private get held(): Carry | null {
    return this.carry && !this.carry.parked ? this.carry : null;
  }

  /** At rest on the walkthrough's surface with a scene to play: cards open there as they do in its own window. */
  private get onScene(): boolean {
    return this.carry?.parked === true && this.tour?.inScene === true;
  }

  /** Not somewhere a card can open: carried, or on the walkthrough's surface to be. */
  private get away(): Carry | null {
    return this.onScene ? null : this.carry;
  }

  /**
   * The window this island wants — see `foldFor` in core/fold.ts.
   *
   * Wants, not has. Rust is only asked once the island has finished settling,
   * and then takes an IPC round trip to do it; `windowFold` is what the window
   * actually is by the time anything is drawn.
   */
  private fold(): Fold {
    // The "+" card hangs beside the tab, outside the two small windows a
    // docked island rests in: while it is up the window is the panel, as the
    // Mac's always is (docs/parity/README.md). And while a timer's light is
    // around the island, which is outside both of them too.
    if (this.pickerOpen || TimerLight.isOn || NewYear.isMoving) return "panel";
    return foldFor(
      State.mode,
      State.settings.alwaysVisible,
      this.anchorGeom.hug,
      this.anchorGeom.free != null,
    );
  }

  /**
   * Where the island is drawn inside the window — see `islandOrigin`.
   *
   * `windowFold` rather than `fold()`, so this follows the window the island
   * is in and not the one it has asked for: through a shrink it goes on using
   * the panel's offsets, which is the only pair that is right while the panel
   * is still up.
   *
   * Carried, it is wherever the hand has it, centred on `carryX`/`carryY`. A
   * docked island is drawn in both of the small windows — the strip it hides
   * as, and the tab and handle it rests in — against the bezel, from the top.
   */
  private origin(w: number, h: number): { x: number; y: number } {
    const c = this.carry;
    if (c?.parked) {
      const at = panelOrigin(this.position, { w: c.screen.width, h: c.screen.height }, c.work, METRICS, RULES_PC);
      return { x: at.x + islandX(this.anchorGeom, w), y: at.y + islandY(this.anchorGeom, h) };
    }
    if (c) return { x: c.pointer.x + this.carryX.value - w / 2, y: c.pointer.y + this.carryY.value - h / 2 };
    const dock = this.anchorGeom.dock;
    if (dock && this.windowFold !== "panel") {
      const windowW = this.windowFold === "strip" ? DOCK_STRIP_W : TAB_W;
      return { x: dock.side === "left" ? 0 : windowW - w, y: 0 };
    }
    return islandOrigin(this.anchorGeom, this.windowFold === "bar", w, h);
  }

  private targetSize(): { w: number; h: number; r: number } {
    const { w, h } = islandSize(this.drawMode(), State.view, State.chatHistory.length,
                                State.settings.homeContent,
                                State.replyAttachments.length, State.replyNotice != null,
                                State.homeShowsPlayer, this.bodyOverflow(), undefined, this.form(), this.tabSlotCount());
    const r = State.mode === "expanded" ? EXPANDED_CORNER : ROUNDED_CORNER;
    return { w, h, r };
  }

  /**
   * The display the island is on, as Rust last reported it: its key, which
   * says whose spot the island takes, and the work area a dropped point or a
   * dock is a fraction of.
   */
  setScreen(info: ScreenInfo) {
    const key = info.key ?? "";
    const hopped = this.screenKey !== "" && key !== this.screenKey && !this.carry;
    this.screenKey = key;
    this.area = { w: info.workWidth, h: info.workHeight };
    this.screenSize = { w: info.width, h: info.height };
    this.screenWork = workOf(info);
    // Re-resolve: the same fraction on a different work area is a different
    // pixel, which is the whole point of keeping it as a fraction — and another
    // display can keep a spot of its own.
    this.applyPosition(this.livePosition());
    if (hopped && State.mode !== "expanded") this.arrive();
    // Another display can mean another scale, and a page is placed in pixels.
    this.pages.refresh();
  }

  /**
   * On another display it is simply there, as the copy it takes the place of
   * was: whatever was still folding or turning is over, and the pointer it
   * followed has not asked for it. The two together were the island opening
   * and closing as the pointer went from one display to the next —
   * `AppState.placementSnap` on the Mac.
   */
  private arrive() {
    const { w, h, r } = this.targetSize();
    this.aimedH = h;
    this.cardFold = null;
    this.tabMotionUntil = 0;
    this.tabLeavingUntil = 0;
    this.islandEl.classList.remove("into-tab");
    this.tabSlotsEl.style.transition = "none";
    this.tabSlotsEl.style.opacity = "1";
    this.width.jump(w);
    this.height.jump(h);
    this.radius.jump(r);
    this.shoulder.jump(this.shoulderTarget());
    this.lifted.jump(0);
    this.ringOpen.jump(0);
    const p = botPosition(this.drawMode(), State.view, h, State.uploadProgress,
                          State.settings.homeContent, State.homeShowsPlayer, this.form(),
                          this.tabMochiSlot());
    this.botCx.set(p.cx);
    this.botCy.set(p.cy);
    this.botSize.set(p.diameter / 0.6);
    this.clearWakeDwell();
    this.wasHovering = false;
    this.wasInIsland = false;
    this.hoppedAt = performance.now();
    this.dirty = true;
    this.applyGeometry();
    this.ensureRunning();
  }

  /** The island came to the pointer, not the pointer to it: shut until it has left once. */
  private hushAfterHop() {
    if (performance.now() - this.hoppedAt >= HOP_SETTLE_MS) return;
    this.hoppedAt = -Infinity;
    this.hoverGate.afterDrop();
  }

  /** Where the island sits on its display: that display's own spot, or the default. */
  private livePosition(): string {
    // On the walkthrough's surface it rests where that put it, which is stored nowhere.
    if (this.stageSpot?.key === this.screenKey) return this.stageSpot.position;
    return displayPosition(this.screenKey, State.settings.displayPositions ?? {}, State.settings.position);
  }

  /** The height the island was last sent to. */
  private aimedH = 0;

  /**
   * Aims every animated dimension at the current target. Called again whenever
   * the target changes, mid-flight included: `Tracked` carries position and
   * velocity across the switch, so a close interrupted by the pointer coming
   * back turns around instead of finishing and replaying.
   */
  private animateGeometry(shrinking: boolean) {
    const { w, h, r } = this.targetSize();
    this.aimedH = h;
    const now = performance.now();
    // Out of a docked tab and back into one is its own slower, critically
    // damped spring, the same both ways: no notch hides the end of it
    // (IslandMotion.modeChange).
    const onTab = now < this.tabMotionUntil && !this.held && this.form() === "tab";
    // The year's card opens, grows and goes on one spring that never passes by.
    const year = this.yearOpens || (State.view === "newYear" && (State.mode === "expanded" || NewYear.isMoving));
    const drive = (t: Tracked, v: number) => {
      if (year && reducedMotion()) t.jump(v);
      else if (year) t.springTo(v, CARD_RESPONSE, 1, now);
      else if (onTab) t.springTo(v, TAB_CLOSE_RESPONSE, TAB_CLOSE_DAMPING, now);
      else if (shrinking) t.curveTowards(v, CLOSE_MS, now);
      else t.springTo(v, OPEN_RESPONSE, OPEN_DAMPING, now);
    };
    drive(this.width, w);
    drive(this.height, h);
    drive(this.radius, r);
    // What goes with the shape goes on its spring: one motion, not four that
    // happen to start together.
    const inHand = this.held != null && this.held.phase !== "landing";
    drive(this.shoulder, this.shoulderTarget());
    drive(this.lifted, inHand ? 1 : 0);
    drive(this.ringOpen, this.ringShown && !this.away ? 1 : 0);
    this.ensureRunning();
  }

  /** The tab's shoulders are a resting docked tab's, and one gliding into its spot grows them on the way. */
  private shoulderTarget(): number {
    return this.anchorGeom.dock != null && this.drawMode() === "compact"
      && (!this.held || this.held.phase === "landing") ? 1 : 0;
  }

  /**
   * A card's contents while the shape is on its way open or shut.
   *
   * On a docked tab they are scaled with the card, always exactly as wide as
   * it, so nothing is cut, nothing spills past its edge and nothing arrives
   * before the rest. Against a bezel, which hides the end of the fold, they
   * keep their size and their hold on it and fade. `IslandFoldScale`.
   */
  private placeCard(w: number, hh: number) {
    let fold = this.cardFold;
    if (fold && performance.now() >= fold.until) {
      fold = this.cardFold = null;
      this.dirty = true;
    }
    const st = this.contentEl.style;
    if (!fold) {
      if (!this.cardPlaced) return;
      this.cardPlaced = false;
      for (const k of ["left", "top", "right", "bottom", "width", "height", "transform", "transition"]) {
        st.removeProperty(k);
      }
      return;
    }
    this.cardPlaced = true;
    const full = fold.size ?? this.targetSize();
    st.right = "auto";
    st.bottom = "auto";
    st.width = `${full.w}px`;
    st.height = `${full.h}px`;
    st.left = `${(w - full.w) / 2}px`;
    if (fold.gone != null) {
      const k = clamp((fold.gone - performance.now()) / YEAR_FADE_OUT_MS, 0, 1);
      st.top = `${(hh - full.h) / 2}px`;
      st.transform = `scale(${Math.min(1, w / full.w, hh / full.h)})`;
      st.transition = "none";
      st.opacity = String(k * k * (3 - 2 * k));
    } else if (fold.tab) {
      const s = full.w > 0 ? clamp(w / full.w, 0, 1) : 1;
      const k = clamp((s - 0.12) / 0.38, 0, 1);
      st.top = `${(hh - full.h) / 2}px`;
      st.transform = `scale(${s})`;
      st.transition = "none";
      st.opacity = String(k * k * (3 - 2 * k));
    } else {
      // Held to the edge it folds into.
      st.top = this.anchorGeom.edge === "bottom" && !this.anchorGeom.dock ? `${hh - full.h}px` : "0";
      st.transition = `opacity ${CONTENT_FADE_OUT_MS}ms ease-out`;
      st.opacity = "0";
    }
  }

  private applyGeometry() {
    const rect = this.islandRect();
    const { w, h: hh } = rect;
    // Never more than half a side, as the Mac's `IslandShape` takes it: a hidden
    // tab is a strip 4 wide, and CSS would round it by the whole of that.
    const r = Math.min(this.radius.value, w / 2, hh / 2);
    this.islandEl.style.width = `${w}px`;
    this.islandEl.style.height = `${hh}px`;
    // Written here rather than in the stylesheet because an inline style set
    // every frame would win over any CSS rule anyway. At the bottom, rewriting
    // `top` as the height animates is what makes the island grow up out of the
    // edge and retract back into it.
    this.islandEl.style.left = `${rect.x}px`;
    this.islandEl.style.top = `${rect.y}px`;
    this.islandEl.style.transform = "none";
    // In the hand it is out in the open, rounded the whole way round: the two
    // corners on the bezel round as it comes off it, and square again as it
    // lands (`IslandShape.lift`).
    const lifted = clamp(this.lifted.value, 0, 1);
    this.islandEl.style.borderRadius = radiusCss(this.anchorGeom, r, r * lifted);
    // Resting as a docked tab it is OpenBot's dock — `IslandShape` with its
    // shoulders grown in: concave ears into the bezel, convex corners into the
    // inner side — as a clip over the rectangle, which the strip, a carried
    // bar and an open card keep.
    const dock = this.anchorGeom.dock;
    // They come and go with the card's own spring, so the tab opens out of its
    // outline and folds back into it rather than changing shape in one frame.
    const s = clamp(this.shoulder.value, 0, 1);
    const shouldered = dock != null && s > SHOULDER_GONE;
    this.islandEl.style.clipPath = shouldered
      ? `path("${outlinePath(w, hh, dock.side === "right", EAR_RADIUS * s, r + (CORNER_RADIUS - r) * s)}")`
      : "";
    // The foot's snow lies on the shoulder's floor, wherever that has got to.
    this.snow.setFootDrop(EAR_RADIUS * (1 - s));
    // Against any other bezel the island keeps its whole rectangle and grows
    // two ears outside it (`IslandShape.ears`: style.css's `[data-ears]`, the
    // prototype's own). The hidden strip has no room for them and a carried
    // bar is out in the open.
    const square = squareEdge(this.anchorGeom);
    const eared = square != null && !shouldered && this.drawMode() !== "hidden" && !this.held;
    if (eared) this.islandEl.dataset.ears = square;
    else delete this.islandEl.dataset.ears;
    // Against the bottom bezel the floor runs out onto the ears, so the snow
    // reaches the edge of the screen as the black does: the bank is an ear
    // wider each side, clipped to the island's own outline, ears included.
    // The light has the island's silhouette, ears and all, and spills out of
    // it wherever the window has the room: not out of one that is the bar.
    const pad = shouldered ? 0 : BEZEL_EAR;
    const place: GlowPlace = {
      w, h: hh, x: rect.x, y: rect.y, pad, clipped: shouldered,
      outline: shouldered
        ? outlinePath(w, hh, dock.side === "right", EAR_RADIUS * s, r + (CORNER_RADIUS - r) * s)
        : islandOutlineD(this.held ? null : square, w, hh, r, eared, pad, pad),
      spill: this.collapsed || this.away ? 0 : State.mode === "expanded" ? 34 : 16,
    };
    this.glow.place(place);
    this.tourLight.place(place);
    const outline = {
      x: rect.x, y: rect.y, width: w, height: hh, corner: r,
      edge: this.held ? "none" as const : square ?? "none" as const, shoulder: dock ? s : 0, lift: lifted,
    };
    this.timeLight.place(outline);
    this.yearLight.place(outline, () => this.workInWindow());
    if (this.away) NewYear.picked();
    const reach = eared && square === "bottom" ? BEZEL_EAR : 0;
    this.snow.resize(w, hh, reach,
      shouldered ? "" : islandOutlineD(this.held ? null : square, w, hh, r, eared, reach, SNOW_BAND - hh));
    this.placeCard(w, hh);
    NewYear.size = this.cardFold?.size ?? { w, h: hh };
    // These follow the island as it resizes, so they belong here rather than in
    // the state-driven DOM sync. Standing up as a tab, the column of slots goes
    // under Mochi (core/tab.ts) and the cue — the clock or the glass — takes
    // its slot; lying down, the bar's right-hand side (`restingLayout`).
    const resting = restingLayout(w, hh);
    const cueAt = resting.isVertical ? this.tabSlots().findIndex((slot) => slot.kind === "cue") : -1;
    const c = cueAt >= 0 ? slotCenter(cueAt) : resting.contentCenter;
    // On its bezel, and at the middle of a card growing out of the tab or
    // folding into it, which is where the tab was and will be.
    const between = this.cardFold != null || this.tabLeavingUntil > 0;
    this.tabSlotsEl.style.left = `${dock?.side === "right" ? rect.x + w - TAB_W : rect.x}px`;
    this.tabSlotsEl.style.top = `${rect.y + (between ? (hh - tabHeightFor(this.tabSlotCount())) / 2 : 0)}px`;
    this.miniGrid.style.left = `${c.x - 14.5}px`;
    this.miniGrid.style.top = `${c.y - 14.5}px`;
    this.miniGrid.style.transform = resting.miniGridScale < 1 ? `scale(${resting.miniGridScale})` : "";
    this.compactTimer.place(w, hh, resting.isVertical ? c : null);
    // The glass is 12 × 14.4 and takes the mini grid's seat: its centre 40 px
    // in from the right, where Mochi's is 40 px in from the left.
    this.compactSip.el.style.left = `${c.x - 6}px`;
    this.compactSip.el.style.top = `${c.y - 7.2}px`;
    this.greetingCanvas.style.left = `${(w - EXPANDED_W) / 2}px`;
    this.uploadCanvas.el.style.left = `${(w - EXPANDED_W) / 2}px`;
    // The ring hangs off the island's edge, so it moves with it rather than
    // with the state that decides what is on it.
    this.syncRing();
    this.placeHandle(rect);
    this.placePicker(rect);

    // In the hand the window is the carry's surface, which lets everything
    // through whatever it is told: nothing to hit-test until it has landed.
    // The walkthrough's takes the mouse over the island, wherever that is.
    if (this.carry && !this.carry.demo) return;
    const want = this.clickRect();
    const p = this.pushedRect;
    // `y` belongs in this comparison: moving the island to another edge changes
    // it without touching the size, and Rust would keep hit-testing the old spot.
    if (
      Math.abs(p.x - want.x) > 0.5 ||
      Math.abs(p.y - want.y) > 0.5 ||
      Math.abs(p.w - want.w) > 0.5 ||
      Math.abs(p.h - want.h) > 0.5
    ) {
      this.pushedRect = want;
      void Bridge.setIslandRect(want.x, want.y, want.w, want.h);
    }
  }

  /**
   * Focuses a pill and opens what it stands for — the island's pills and the
   * ring's discs are the same click.
   */
  private openPill(id: string) {
    State.setFocus(id);
    // A click opens the island; clicking the same pill again, while the island
    // it opened is still up, also opens the service behind it. Read before the
    // memory is updated, and the island half runs either way, so two clicks
    // are "the island, then the service". The pointer goes into the memory
    // with it, for the second click that misses the button because opening a
    // view moved the ring out from under it.
    const second = opensTarget(id, this.lastPillClick);
    this.lastPillClick = second ? null : { pill: id, pointer: { ...this.pointer } };

    // The message pills exist to be answered, so they open everything still
    // waiting rather than a card about a socket. Notifications stands for both
    // services at once, so it opens the one queue instead of picking a service
    // to be first.
    if (id === NOTIFICATIONS_PILL) {
      State.openAllMessageLists();
      this.setView("messages");
      return;
    }
    const source = sourceForPill(id);
    if (source) {
      State.openMessageList(source);
      this.setView("messages");
      if (second) this.openPillTarget(id);
      return;
    }
    // Every other pill lands on Home with itself in focus, which for Now
    // Playing is the player. The Mac has done this since the pill was
    // unreachable any other way.
    this.setView("overview");
    if (second) this.openPillTarget(id);
  }

  /** The pill clicked last and where — the memory `opensTarget` reads. */
  private lastPillClick: PillClick | null = null;

  /** Where the pointer was when it last went down, in screen coordinates. */
  private pointer = { x: 0, y: 0 };
  /** A press inside this window has gone down and not yet come up. */
  private pressing = false;
  /** What waits for that press to be over — `afterPress`. */
  private afterPressQueue: (() => void)[] = [];

  /**
   * Every click, before the thing under it gets a say.
   *
   * Two jobs: remember where the pointer is, so a pill click can record it,
   * and catch the second click of a pair that missed its button because
   * opening a view resized the island and the ring moved with it. A pointer
   * that has not moved since the first click is what makes it the same pair —
   * `clickCount` would be asking for a double click at the system's pace all
   * over again, which is the thing that made this unreliable. And a third:
   * knowing whether a press is still down, which `letFieldGo` waits out.
   */
  private watchPointer() {
    // Whether a press is still down, for `afterPress`. Over when it comes up,
    // is cancelled, or the window loses the focus under it — a press that
    // ends somewhere this window never hears about.
    const released = () => {
      this.pressing = false;
      const waiting = this.afterPressQueue.splice(0);
      // The click a release makes is dispatched in the same task as the
      // release itself, so a timer started here runs once that click's
      // handler has.
      if (waiting.length > 0) window.setTimeout(() => { for (const then of waiting) then(); }, 0);
    };
    window.addEventListener("pointerup", released, true);
    window.addEventListener("pointercancel", released, true);
    window.addEventListener("blur", released);
    window.addEventListener(
      "pointerdown",
      (e) => {
        this.pressing = true;
        this.pointer = { x: e.screenX, y: e.screenY };
        // A press anywhere but on the open picker closes it, as it would a
        // menu. On the "+" itself the release must not open it straight back.
        if (this.pickerOpen && !this.pickerEl.contains(e.target as Node)) {
          this.setPickerOpen(false);
          this.pickerClosedByPress = this.islandEl.contains(e.target as Node);
        }
        const last = this.lastPillClick;
        if (last && opensTargetAt(this.pointer, last)) {
          // Cleared first, so the button's own handler cannot open the same
          // thing again off the same pair of clicks.
          this.lastPillClick = null;
          this.openPillTarget(last.pill);
        }
      },
      true,
    );
  }

  /**
   * The app or page behind a pill — the second click, and the ↗ button.
   *
   * Port of `openPillTarget` in PillActions.swift. The message services are
   * resolved in Rust, which is where their address is kept.
   */
  private openPillTarget(id: string) {
    if (id === CLAUDE_CODE_PILL) {
      void Bridge.openInVSCode(State.focusTask?.sessionCwd ?? null);
      return;
    }
    if (id === "integration_music") {
      // The application that is playing, and the window with the track in it
      // when there is one — `MusicController.openNowPlayingTab`. Notchy is
      // the Christmas music's player: there is nothing to bring forward.
      if (ChristmasMusic.active) return;
      const media = State.media;
      if (media.sourceId) void Bridge.mediaOpenSource(media.sourceId, media.title);
      return;
    }
    const source = sourceForPill(id);
    if (source) void Bridge.openMessageService(source);
  }

  /**
   * Rebuilds the ring when what it holds changes, and places it every time the
   * island moves or resizes.
   *
   * Cheap to call: the key is what the buttons are, so an animating island
   * re-places the discs it already has rather than making them again.
   */
  private syncRing() {
    // Always there, and hidden while the island rests: taken in and out with
    // the mode, each disc was put straight down where the open card's edge
    // would end up, out in the air beside a card still growing toward it.
    const buttons = ringDrawn(State.edgeButtons, State.settings.agendaEnabled, Jarvis.enabled);
    // The site's disc is named after its address, so that is part of what the
    // ring is built from.
    const key = buttons.map((b) => `${b.side}:${b.action}`).join("|")
      + (buttons.some((b) => b.action === "site") ? `|${State.settings.siteUrl}` : "");
    if (key !== this.ringKey) {
      this.ringKey = key;
      this.ringPlaces = null;
      clear(this.ringEl);
      this.ring = buttons.map((button) => {
        const el = this.buildRingButton(button);
        this.ringEl.append(el);
        return { el, button };
      });
    }
    this.placeRing();
  }

  private placeRing() {
    const open = this.ringShown && !this.away;
    const p = clamp(this.ringOpen.value, 0, 1);
    const shown = this.ring.length > 0 && (open || p > 0.001);
    this.ringEl.style.display = shown ? "" : "none";
    this.ringEl.classList.toggle("on", open);
    if (!shown) return;
    const rect = this.islandRect();
    // Which side each disc goes on is decided by where the island is headed,
    // not where the spring has got to: a card growing past a bezel must not
    // send its discs round the island and back mid-flight. A card folding
    // keeps the sides it had.
    if (open || !this.ringPlaces) {
      const target = this.targetSize();
      this.ringPlaces = this.ringPlacement(this.ring.map((b) => b.button), target.w, target.h);
    }
    const placed = this.ringPlaces;
    const centres = placedCentres(placed, rect.w, rect.h);
    placed.forEach(({ button, placement }, i) => {
      const slot = this.ring.find((b) => b.button === button);
      if (!slot) return;
      // Each one rides the edge it hangs from, out and back, and shows only
      // as that edge reaches it — `IslandRingRide`.
      const c = centres[i];
      const there = ringReveal(placement, c, rect.w, rect.h, p);
      slot.el.style.left = `${rect.x + c.x - RING_D / 2}px`;
      slot.el.style.top = `${rect.y + c.y - RING_D / 2}px`;
      slot.el.style.opacity = String(there);
      slot.el.style.transform = `scale(${0.55 + 0.45 * there})`;
    });
  }

  /**
   * Where each disc on the border is drawn around an island `w` × `h`: on its
   * own side, unless that side faces a bezel — `IslandPlacement.placed`. What
   * can be reached is the window and the display's work area together, in the
   * island's own space; a side with less than a disc's room in it sends its
   * discs to the row under the island, else to the row over it.
   */
  private ringPlacement(buttons: readonly EdgeButton[], w: number, h: number): PlacedEdgeButton[] {
    if (buttons.length === 0) return [];
    const o = this.origin(w, h);
    const work = this.workInWindow();
    const reach = intersect({ x: 0, y: 0, w: PANEL_W, h: PANEL_H }, work);
    if (this.onScene) {
      // The surface is the whole display, and the window is not at its corner:
      // the discs go where they would around the card in its own window.
      reach.x += this.screenWork.x - work.x;
      reach.y += this.screenWork.y - work.y;
    }
    const area = { x: reach.x - o.x, y: reach.y - o.y, w: reach.w, h: reach.h };
    return ringPlaced(buttons, ringBlocked({ x: 0, y: 0, w, h }, area));
  }

  /**
   * The display's work area inside the panel, for the position the island is
   * at: the window is where `panelOrigin` puts it, as island.rs does.
   */
  private workInWindow(): Rect {
    const work = this.screenWork;
    const o = panelOrigin(this.position, this.screenSize, work, METRICS, RULES_PC);
    return { x: work.x - o.x, y: work.y - o.y, w: work.w, h: work.h };
  }

  /**
   * The handle under a docked tab, at rest: the arc, curling toward the bezel
   * like the shoulder above it, and the band under the tab that catches a
   * press — `IslandDockHandle` and `IslandGrab.handleZone`.
   * Not while it is carried, nor open, nor hidden into the strip.
   */
  private placeHandle(rect: { x: number; y: number; w: number; h: number }) {
    const dock = this.anchorGeom.dock;
    const shown = dock != null && !this.held && State.mode === "compact" && State.settings.enabled
      && formOf(this.anchorGeom) === "tab";
    this.handleEl.classList.toggle("on", shown);
    if (!dock) return;
    const zone = handleZone({ w: rect.w, h: rect.h });
    const st = this.handleEl.style;
    st.left = `${rect.x + zone.x}px`;
    st.top = `${rect.y + zone.y}px`;
    st.width = `${zone.w}px`;
    st.height = `${zone.h}px`;
    // A quarter arc from the tab's midline just above its bottom tip, round to
    // the bezel — curling the way the shoulder above it does (`handleArc` in
    // core/tab.ts). In the band's own space, which starts at the bottom tip.
    const a = handleArc(rect.h, dock.side === "right");
    const sx = a.cx - zone.x, sy = a.cy - a.r - zone.y;
    const ex = (dock.side === "right" ? a.cx + a.r : a.cx - a.r) - zone.x, ey = a.cy - zone.y;
    this.handlePath.setAttribute("d", `M ${sx} ${sy} A ${a.r} ${a.r} 0 0 ${a.clockwise ? 0 : 1} ${ex} ${ey}`);
  }

  /** One disc: a pill's colour and its mark on the island's own black. */
  private buildRingButton(button: EdgeButton): HTMLElement {
    const task = State.tasks.find((t) => t.id === button.action)
      ?? INTEGRATION_AGENTS.find((t) => t.id === button.action);
    const built = edgeAction(button.action);
    const tint = task?.color ?? built?.color ?? "#8E939C";
    const label = t(task?.name ?? built?.title ?? button.action);

    // A drawn mark keeps its own colours and gets the Mac's 16 px; a symbol is
    // tinted by the disc and sits a hair smaller, the way it does there.
    //
    // The site draws its own mark, sized against the whole disc as the Mac's
    // is — the rings reach under half the tile they were measured on, so the
    // disc is the tile — in the disc's tint. It is named by where it goes.
    const logo = PILL_LOGOS[button.action];
    const site = button.action === "site" && !task;
    // Jarvis's is the radar of his own site, turning, in the light he has on.
    const mark = button.action === "jarvis"
      ? jarvisMark(20, true, () => JarvisLooks.worn().light)
      : site
      ? siteGlyph(RING_D)
      : logo
        ? logo(16)
        : svg(RING_MARKS[button.action] ?? ICONS.ellipsis, 15);
    // As wide as the disc, so wider than the room inside its border: it must
    // not be shrunk to fit, or the mark comes out 6 % small.
    if (site) mark.style.flex = "none";

    const el = h("button", {
      class: "ring-btn",
      title: site ? siteHost(State.settings.siteUrl) : label,
      onclick: () => this.pressRingButton(button.action),
    }, mark);
    el.style.setProperty("--tint", tint);
    el.style.width = `${RING_D}px`;
    el.style.height = `${RING_D}px`;
    return el;
  }

  private pressRingButton(action: string) {
    // The built-ins are silent, as IslandEdgeAction.perform() is on the Mac;
    // only a pill blips, the way its openPill does.
    //
    // The site opens as a notification would — `hookExpand` on the Mac — so it
    // waits out the greeting, and does nothing over a screen that is already
    // up: one screen at a time, and only the user takes one away.
    if (action === "site") {
      this.alert("web");
      return;
    }
    switch (action) {
      case "clipboard":
        void Bridge.toggleClipboardWindow();
        return;
      case "timer":
        this.setView("timer");
        return;
      case "settings":
        // The ring's gear opens on Dynamic Island, where the ring is set up.
        void Bridge.openSettingsWindow("island");
        return;
      case "hydration":
        // What the header tab did: opening it by hand ends whatever the
        // reminder card had moved on to say.
        Hydration.clearPrompt();
        this.setView("hydration");
        return;
      case "agenda":
        this.setView("agenda");
        return;
      case "jarvis":
        Jarvis.openByHand();
        this.setView("jarvis");
        return;
      case "chat":
        // The built-in chat, or ChatGPT's own page when that is what the user
        // asked for — the choice the header's chat tab makes.
        this.setView(State.settings.webChat ? "webchat" : "prompt");
        return;
      default:
        // A pill: the same thing clicking it in the island does, so the
        // message pills open what is waiting rather than a card about a socket.
        Sound.play("blip");
        this.openPill(action);
    }
  }

  /**
   * Island rect in window coordinates (origin top-left of the 720×320 window),
   * as currently drawn — the animated size, mid-flight included.
   */
  private islandRect(): { x: number; y: number; w: number; h: number } {
    const w = this.width.value;
    const hh = this.height.value;
    return { ...this.origin(w, hh), w, h: hh };
  }

  /** What the last body measurement was for, so a card does not re-wrap a
   *  paragraph on every frame of its own spring. */
  private bodyOverflowMemo: { key: string; value: number } | null = null;

  /**
   * How much taller than its three rows the message on screen needs the card
   * to be: the body past its two reserved lines, and the emoji tray under the
   * reply bar — the twin of `AppState.messageBodyOverflow`.
   *
   * Every consumer of `islandSize` is handed the same number: the window rect
   * and Mochi's placement are worked out separately, and they have to agree or
   * he floats outside the card.
   */
  private bodyOverflow(): number {
    // The direct card's body is what is being typed, measured by that card
    // as it is typed rather than from a message that arrived.
    if (State.view === "direct") return writingOverflow(Composer.draftOverflow, State.replyEmojisOpen);
    if (State.view === "jarvis") return jarvisExtraHeight();
    if (State.view === "newYear") return NewYear.extraHeight;
    const message = State.view === "message"
      ? State.activeMessage
      : State.view === "overview" ? State.homeMessage : null;
    return this.bodyOverflowOf(message)
      + emojiTrayHeight(message?.conversationId != null, State.replyEmojisOpen);
  }

  /** The body's half. Zero with the preference off, except for a voice
   *  message, always shown whole under its player, and a photo. */
  private bodyOverflowOf(message: InboxMessage | null): number {
    const full = State.settings.messageFullBody;
    const hidden = State.settings.hideCharacters;
    const voice = message?.audio != null;
    const photo = message?.photo ?? null;
    const media = message ? messageMedia(message) : "";
    const caption = message?.text ?? null;
    // The body is in the key because a voice message keeps its id while its
    // transcript arrives and grows it; the photo, because one can be put on a
    // message after it arrived, and measured only once it is here; the media,
    // because a server that left the files out of the post adds them later.
    const key = `${message?.id ?? "-"}|${message?.body.length ?? 0}|${voice}|${photo?.fileId ?? ""}`
      + `|${photo?.pixelWidth ?? 0}×${photo?.pixelHeight ?? 0}`
      + `|${media}|${caption?.length ?? 0}|${full}|${hidden}`;
    if (this.bodyOverflowMemo?.key === key) return this.bodyOverflowMemo.value;
    let value: number;
    if (photo && !voice) {
      // The photo is the message, so it is drawn whatever the preference says
      // and the card always grows to hold it. What was written with it goes
      // under it: two lines at rest, all of it when the card may grow.
      const width = photoColumnWidth(hidden);
      let words = 0;
      if (photo.caption) {
        const tall = measureBodyHeight(photo.caption, width);
        words = PHOTO_CAPTION_GAP + (full ? tall : Math.min(tall, MESSAGE_BODY_TWO_LINES));
      }
      const picture = photoDisplaySize(photo.pixelWidth, photo.pixelHeight, width).h;
      value = picture + words - MESSAGE_BODY_TWO_LINES;
    } else if (voice) {
      // The player always takes its own row above the two lines, and the card
      // grows for all that was said whatever the preference says. Measured in
      // the column the card really has, less what the transcript keeps clear
      // of its scrollbar: any wider and a long one comes out a line short,
      // and scrolls for no reason.
      const words = Math.max(
        MESSAGE_BODY_TWO_LINES,
        measureBodyHeight(message?.body ?? "", photoColumnWidth(hidden) - VOICE_SCROLLER_ROOM),
      );
      value = VOICE_PLAYER_HEIGHT + VOICE_GAP + words - MESSAGE_BODY_TWO_LINES;
    } else if (media === "files") {
      // The files row takes the two lines' place, and what was written with
      // the files goes under it: two lines at rest, all of it when the card
      // may grow — `MessageBodyMetrics.overflow`'s `files`.
      let words = 0;
      if (caption) {
        const tall = measureBodyHeight(caption, photoColumnWidth(hidden));
        words = VOICE_GAP + (full ? tall : Math.min(tall, MESSAGE_BODY_TWO_LINES));
      }
      value = FILE_ROW_HEIGHT + words - MESSAGE_BODY_TWO_LINES;
    } else {
      const body = full ? message?.body : null;
      const tall = body ? measureBodyHeight(body, messageBodyWidth(hidden)) : 0;
      value = Math.max(0, tall - MESSAGE_BODY_TWO_LINES);
    }
    this.bodyOverflowMemo = { key, value };
    return value;
  }

  /**
   * Where the island is headed for the current mode and view.
   *
   * Everything that asks "is the pointer on the island?" uses this rather than
   * the animated rect, so the answer changes when the mode changes and not
   * sixty times on the way there. It is also what Rust hit-tests for
   * click-through, so the window takes the mouse over the whole island from the
   * first frame of the open instead of chasing it.
   */
  private targetRect(): { x: number; y: number; w: number; h: number } {
    const { w, h } = islandSize(this.drawMode(), State.view, State.chatHistory.length,
                                State.settings.homeContent,
                                State.replyAttachments.length, State.replyNotice != null,
                                State.homeShowsPlayer, this.bodyOverflow(), undefined, this.form(), this.tabSlotCount());
    const { x, y } = this.origin(w, h);
    // The ring is part of the island as far as the mouse is concerned: a disc
    // outside this rect would be drawn over a window that lets clicks through,
    // and leaving the island to reach one would fold it away mid-reach.
    const buttons = ringVisible(ringDrawn(State.edgeButtons, State.settings.agendaEnabled, Jarvis.enabled), this.ringShown);
    const chrome = placedChromeBounds(this.ringPlacement(buttons, w, h), w, h);
    return { x: x + chrome.x, y: y + chrome.y, w: chrome.w, h: chrome.h };
  }

  /**
   * What Rust hands the mouse to — `targetRect`, and a resting tab's handle
   * hanging under it, which takes the press that pulls the tab along its edge
   * but opens nothing by hovering, so it is not part of the hover rect. The
   * Mac's `clickRect` unions it the same way.
   */
  private clickRect(): { x: number; y: number; w: number; h: number } {
    const r = this.targetRect();
    // What a scene draws beside the island is not there to be clicked through.
    const drawn = this.onScene ? this.tour?.sceneDrawn : null;
    if (drawn) {
      const x = Math.min(r.x, drawn.x), y = Math.min(r.y, drawn.y);
      return { x, y, w: Math.max(r.x + r.w, drawn.x + drawn.w) - x, h: Math.max(r.y + r.h, drawn.y + drawn.h) - y };
    }
    if (!this.handleEl.classList.contains("on")) return r;
    const t = this.targetSize();
    const o = this.origin(t.w, t.h);
    const z = handleZone({ w: t.w, h: t.h });
    let x = Math.min(r.x, o.x + z.x);
    let y = Math.min(r.y, o.y + z.y);
    let x2 = Math.max(r.x + r.w, o.x + z.x + z.w);
    let y2 = Math.max(r.y + r.h, o.y + z.y + z.h);
    // The "+" card hangs beside the tab, outside the island, like the ring.
    const pk = this.pickerRect(o);
    if (pk) {
      x = Math.min(x, pk.x);
      y = Math.min(y, pk.y);
      x2 = Math.max(x2, pk.x + pk.w);
      y2 = Math.max(y2, pk.y + pk.h);
    }
    return { x, y, w: x2 - x, h: y2 - y };
  }

  /**
   * The wake strip sits where the island will appear. While the window is
   * collapsed it *is* the window, so it fills the viewport; while the window is
   * the full panel it is the only thing near the cursor in the frames between
   * `setCollapsed(false)` and the island animating open.
   */
  private positionWakeStrip() {
    const st = this.wakeStrip.style;
    // A carry's surface is the whole display: no strip in it to wake anything.
    // Nor in the window a docked tab rests in, where the tab is what wakes it
    // and the band under it is the handle's, which opens nothing by hovering.
    st.display = this.carry || (this.anchorGeom.dock && this.collapsed && this.windowFold === "bar")
      ? "none" : "";
    if (this.collapsed) {
      st.inset = "0";
      st.width = "";
      st.height = "";
      return;
    }
    // Against a side it stands up, as the strip a docked island hides into.
    const [w, h] = this.anchorGeom.dock
      ? [DOCK_STRIP_W, tabHeightFor(this.tabSlotCount())]
      : [WAKE_STRIP_W, WAKE_STRIP_H];
    st.inset = "";
    st.width = `${w}px`;
    st.height = `${h}px`;
    st.left = `${islandX(this.anchorGeom, w)}px`;
    st.top = `${islandY(this.anchorGeom, h)}px`;
  }

  // ── Recovery ────────────────────────────────────────────────────────────────

  /**
   * Says, once and quietly, that the last run died and the OS brought Coucou
   * back. Instrumentation while the crash is still unexplained: `coucou.log`
   * keeps the permanent record, this is so the person at the keyboard is not
   * the last to know.
   */
  noteRecovered() {
    const note = h(
      "div",
      { id: "recovered-note" },
      h("span", { class: "rec-dot" }),
      h("span", { text: t("Notchy closed unexpectedly and started again.") }),
    );
    let timer: number | null = null;
    const dismiss = () => {
      if (timer != null) window.clearTimeout(timer);
      timer = null;
      note.remove();
    };
    note.addEventListener("click", dismiss);
    this.contentEl.append(note);
    // Same dwell a notification gets, so it reads like everything else here.
    timer = window.setTimeout(dismiss, State.settings.autoCloseInterval * 1000);
    this.alert(State.defaultView());
  }

  // ── Window collapse (nothing open → a tiny window, zero polling) ────────────
  //
  // Two windows are small enough to park the cursor poll: the invisible wake
  // strip the island retracts into, and the compact bar it rests as when it
  // never folds away. `foldFor` picks between them; here we only care that it
  // is not the panel, because that is what the poll costs.

  private updateWindowCollapsed() {
    // In the hand the window is the carry's surface, and the landing asks for
    // the window it should then be (`settleCarry`); on its way to becoming one,
    // nothing else may resize it.
    if (this.carry || this.lifting) return;
    const wantsCollapse = () => this.fold() !== "panel";
    if (wantsCollapse()) {
      // Collapsed already, but into the other of the two: see `refoldNeeded`.
      // Asking again is the same round trip as the collapse below — Rust puts
      // the window to the fold it should now be, hands it the mouse and
      // settles the poll — with the same tail once it lands.
      if (this.collapseTimer == null && !this.refolding
          && refoldNeeded(this.collapsed, this.windowFold === "bar", this.fold())) {
        this.refolding = true;
        void Bridge.setCollapsed(true, this.tabSlotCount())
          .then(() => {
            // Opened while it was in flight, or picked up: the window is the
            // panel, or the carry's, again.
            if (!this.collapsed || this.carry) return;
            this.windowFold = this.fold();
            this.positionWakeStrip();
            this.applyGeometry();
          })
          .finally(() => {
            this.refolding = false;
          });
        return;
      }
      // Already there, or already on its way. Every `settings-changed` comes
      // through here too and a volume drag emits a stream of them: clearing and
      // re-arming on each would push the collapse out for the length of the
      // drag, and then re-issue one that had already happened — a round of
      // apply_geometry, refresh_click_through and set_active per event.
      if (this.collapsed || this.collapseTimer != null) return;
      // Let the island finish settling into its resting size, then drop the
      // window to it: from there the OS delivers no cursor events, so nothing
      // polls at all and hovering is the DOM's job — `wakeFromDom`.
      this.collapseTimer = window.setTimeout(() => {
        this.collapseTimer = null;
        if (!wantsCollapse() || this.carry || this.lifting) return;
        // The window first, then what is drawn inside it.
        //
        // The two move in opposite directions. The bar's 0,0 is the very screen
        // pixel the panel's own offsets land the island on, so the island
        // holding the bar's offsets inside a window that is still the panel is
        // Mochi painted a panel's width and height away from where it belongs
        // — and `setCollapsed` is an IPC round trip, not a frame. Holding the
        // panel's offsets until the resize lands costs at worst an island
        // clipped out of its own window for that round trip, which is nothing
        // where there was already nothing; the other way round is a teleport
        // and a snap back. It also keeps `setIslandRect`, which `applyGeometry`
        // pushes, from handing Rust a rectangle in a window that does not exist
        // yet: hit-tested against the real one, the bar would be click-through
        // and a click on Mochi would land on whatever is behind it.
        this.collapsed = true;
        void Bridge.setCollapsed(true, this.tabSlotCount()).then(() => {
          // Overtaken: the pointer arrived while this was in flight and the
          // island is already on its way open, which has asked for the panel
          // back. Drawing the bar's offsets now would be the teleport again.
          // Picked up meanwhile, it is drawn on the carry's surface instead.
          if (!this.collapsed || this.carry) return;
          this.windowFold = this.fold();
          this.positionWakeStrip();
          this.applyGeometry();
        });
        // A message's light goes out first: around a bar there is no window for it.
      }, Math.max(this.form() === "tab" ? TAB_MORPH_MS + 40 : 420, SendGlow.left + 40));
      return;
    }
    if (this.collapseTimer != null) {
      window.clearTimeout(this.collapseTimer);
      this.collapseTimer = null;
    }
    if (this.collapsed) {
      // Growing, so the order is the other way about for the same reason: the
      // island takes the panel's offsets first and is clipped out of the bar
      // for the round trip, rather than sitting at the bar's 0,0 inside a
      // window that has already become the panel.
      this.collapsed = false;
      this.windowFold = "panel";
      this.positionWakeStrip();
      this.applyGeometry();
      void Bridge.setCollapsed(false, this.tabSlotCount());
    }
  }

  // ── The docked tab ──────────────────────────────────────────────────────────
  //
  // A docked tab is a dock, OpenBot's: resting the pointer on it opens
  // nothing, and each slot answers a click — Mochi with the card, a pinned
  // button with its view, the "+" with the picker (the Mac's `tabClick`). The
  // column is one list, `tabSlots`, drawn by `syncTabSlots` and hit by
  // `tabClick`, so the two cannot disagree.

  /** `AppState.tabSlots`: Mochi, the cue, the other characters, what is pinned, the "+". */
  private tabSlots(): Slot[] {
    const s = State.settings;
    const known = (s.tabPinned ?? []).filter((id) => tabCanPin(id)
      && (id !== "agenda" || s.agendaEnabled) && (id !== "jarvis" || Jarvis.enabled));
    const cue = FocusTimer.isEngaged || (Hydration.enabled && Hydration.awaiting);
    return slotsFor(known, this.tabCharacterIds(), cue, s.tabHidden ?? [], s.tabOrder ?? []);
  }

  /**
   * The other characters the column can hold, hidden ones included: every
   * task but the one the tab itself wears (`AppState.tabCharacterIDs`). The
   * "+" card lists them too, so one that was right-clicked away has a tick
   * to come back by.
   */
  private tabCharacterIds(): string[] {
    const s = State.settings;
    if (!s.tabShowsAllCharacters || s.hideCharacters) return [];
    const wearer = s.tabCharacter === "automatic" ? State.focusTask?.id ?? null : s.tabCharacter;
    return State.tasks.map((x) => x.id).filter((id) => id !== wearer);
  }

  /**
   * Which slot Mochi stands in, or null once he has been taken off the tab.
   * While a button is being dragged this is where he *draws* — stepping
   * aside with the others — and when he is the one in hand it is the slot he
   * would land in, `tabMochiDragY` holding his centre until he does
   * (`AppState.tabMochiSlot`).
   */
  private tabMochiSlot(): number | null {
    const i = this.tabSlots().findIndex((slot) => slot.kind === "mochi");
    if (i < 0) return null;
    return this.tabDrag ? drawnIndex(i, this.tabDrag) : i;
  }

  /**
   * Mochi's centre while he is the button in hand — island-local, y down.
   * Null whenever he is not (`AppState.tabMochiDragY`).
   */
  private tabMochiDragY(): number | null {
    const drag = this.tabDrag;
    if (!drag) return null;
    return this.tabSlots().findIndex((slot) => slot.kind === "mochi") === drag.from ? drag.y : null;
  }

  private tabSlotCount(): number {
    return this.tabSlots().length;
  }

  /** Resting as a docked tab: drawn as the compact tab, and not in the hand. */
  private tabResting(): boolean {
    return this.anchorGeom.dock != null && this.drawMode() === "compact" && !this.held;
  }

  /** A character chosen for the tab is another pill's, in Mochi's slot; Mochi steps aside. */
  private tabWearsOther(): boolean {
    return this.tabResting() && State.settings.tabCharacter !== "automatic";
  }

  /** The task a slot draws a character for: the loaded one, the catalogue's stand-in, or a built-in's. */
  private tabTask(id: string): AgentTask | null {
    return State.tasks.find((x) => x.id === id) ?? INTEGRATION_AGENTS.find((p) => p.id === id) ?? builtInTask(id);
  }

  private syncTabSlots(slots: readonly Slot[]) {
    const wearer = State.settings.tabCharacter === "automatic" ? null : State.settings.tabCharacter;
    const mascots = new Set(State.settings.tabMascots ?? []);
    const key = `${slots.map(slotKey).join("|")}@${wearer ?? ""}@${[...mascots].join(",")}@${window.devicePixelRatio || 1}`;
    if (key !== this.tabKey) {
      // The same buttons in another order — a dragged one let go — keep
      // their elements and slide into line, as the Mac's keyed views do;
      // anything else is a new column. A column that changed under a drag
      // has new slot numbers, so the drag is over.
      const wasDragging = this.tabDrag != null;
      this.cancelTabDrag();
      const had = this.tabKey;
      this.tabKey = key;
      if (!wasDragging || !this.rearrangeTabSlots(slots, had)) {
        this.tabSlotsEl.replaceChildren(...buildSlots(slots, wearer, (id) => this.tabTask(id), State.tasks,
          mascots, () => Hydration.level));
        pruneMiniBots();
        pruneJarvis();
      }
    }
    showJarvisDots(Jarvis.waiting);
    this.paintTabHover();
  }

  /**
   * The column's elements put in the new order and sent to their slots,
   * when it holds exactly the same buttons: true if it did.
   */
  private rearrangeTabSlots(slots: readonly Slot[], hadKey: string): boolean {
    const byKey = new Map<string, HTMLElement>();
    for (const child of Array.from(this.tabSlotsEl.children) as HTMLElement[]) {
      byKey.set(child.dataset.key ?? "", child);
    }
    const keys = slots.map(slotKey);
    const sameSet = keys.length === byKey.size && keys.every((k) => byKey.has(k))
      && hadKey.split("@").slice(1).join("@") === this.tabKey.split("@").slice(1).join("@");
    if (!sameSet) return false;
    for (const k of keys) this.tabSlotsEl.append(byKey.get(k)!);
    this.paintTabDrag();
    return true;
  }

  private paintTabHover() {
    const children = this.tabSlotsEl.children;
    for (let i = 0; i < children.length; i++) {
      children[i].classList.toggle("hover", i === this.tabHover && this.tabDrag == null);
    }
  }

  // Moving a button along the tab: a dock's buttons are arranged on the dock
  // — press one, drag it up or down, let go. Every slot but the "+" answers,
  // Mochi and the cue included, so the tab is carried by its handle, its
  // shoulders or the "+" instead. core/tab.ts says where a button lands and
  // who steps aside; this wires the press and draws it.

  /**
   * The slot under a press on a resting tab, when it has two or more to
   * arrange; null where the press is a carry. Every slot but the "+" answers
   * — Mochi, the cue, a character, a pinned button — so the whole column can
   * be put in order by hand (`IslandWindowController.movableSlot`).
   */
  private movableSlot(x: number, y: number): number | null {
    const i = this.tabSlotAt(x, y);
    if (i == null) return null;
    const slots = this.tabSlots();
    if (slots[i].kind === "add" || !movableRange(slots)) return null;
    return i;
  }

  /** Which slot of a resting tab a point in window coordinates is on. */
  private tabSlotAt(x: number, y: number): number | null {
    if (!State.settings.enabled || !this.tabResting()) return null;
    const r = this.islandRect();
    return slotAt({ x: x - r.x, y: y - r.y }, this.tabSlotCount());
  }

  /**
   * A right-click on a slot takes it off the tab, there and then: the column
   * closes up and the "+" card holds the tick it comes back by. The "+"
   * itself is that way back, so it keeps its own clicks.
   */
  private tabRightClick(x: number, y: number): boolean {
    const i = this.tabSlotAt(x, y);
    if (i == null) return false;
    const slot = this.tabSlots()[i];
    if (!removable(slot)) return false;
    this.cancelTabDrag();
    if (slot.kind === "pinned") {
      // One tick in the "+" card, not two: a pinned button is taken off by
      // unpinning it (`AppState.hideTabSlot`).
      State.settings.tabPinned = (State.settings.tabPinned ?? []).filter((id) => id !== slot.id);
    } else {
      const key = slotKey(slot);
      const away = State.settings.tabHidden ?? [];
      if (!away.includes(key)) State.settings.tabHidden = [...away, key];
    }
    void Bridge.saveSettings(State.settings);
    Sound.play("pop");
    this.buildPicker();
    State.notify();
    return true;
  }

  /** Every move of such a press: past the threshold the button lifts and follows the pointer along the column. */
  private tabDragMoved(e: PointerEvent) {
    const press = this.tabPress;
    if (!press) return;
    const run = movableRange(this.tabSlots());
    if (!run) return;
    const y = e.clientY - this.islandRect().y;
    if (!this.tabDrag) {
      if (Math.hypot(e.screenX - press.x, e.screenY - press.y) <= THRESHOLD) return;
      // The press that would have opened the button's view is spent, and
      // the tab stays up for as long as the hand is on it.
      this.pendingClick = false;
      this.setPickerOpen(false);
      this.fsm.cancelTimers();
    }
    const next: Drag = { from: press.slot, y: dragY(y, run), to: dropIndex(y, run) };
    if (!this.tabDrag || next.y !== this.tabDrag.y || next.to !== this.tabDrag.to) {
      this.tabDrag = next;
      this.paintTabDrag();
    }
  }

  /** The release of such a press: true when it had become a drag, which the drop ends; a press that went nowhere is the click it always was. */
  private finishTabDrag(): boolean {
    if (!this.tabPress) return false;
    this.tabPress = null;
    const drag = this.tabDrag;
    if (!drag) return false;
    this.tabDrag = null;
    this.moveTabSlot(drag.from, drag.to);
    this.paintTabDrag();
    return true;
  }

  /** Whatever the hand was doing to the tab is over: the island changed mode or the column changed under it. */
  private cancelTabDrag() {
    this.tabPress = null;
    if (this.tabDrag) {
      this.tabDrag = null;
      this.paintTabDrag();
    }
  }

  /**
   * A button let go in another slot: the column follows the pointer, and the
   * order is kept by key, so Mochi and the cue and the characters move as
   * freely as the pinned buttons do. What is not drawn — a built-in switched
   * off, a task that has ended — keeps its place in the order and comes back
   * to it (`AppState.moveTabSlot`).
   */
  private moveTabSlot(from: number, to: number) {
    const slots = this.tabSlots();
    const run = movableRange(slots);
    if (!run) return;
    const shown = slots.slice(run.lo, run.hi).map(slotKey);
    const next = reordered(shown, from, to, run);
    if (next.join() === shown.join()) return;
    const drawn = new Set(next);
    const order = State.settings.tabOrder ?? [];
    State.settings.tabOrder = [...next, ...order.filter((key) => !drawn.has(key))];
    // Settings reads the pinned list top to bottom, so it follows too.
    const pinned = next.map(pinnedID).filter((id): id is string => id != null);
    const moved = new Set(pinned);
    State.settings.tabPinned = [...pinned, ...(State.settings.tabPinned ?? []).filter((id) => !moved.has(id))];
    void Bridge.saveSettings(State.settings);
    this.buildPicker();
    State.notify();
  }

  /**
   * Each slot's element at its slot — or, mid-drag, where it steps aside to,
   * the one in hand under the pointer. Mochi rides the column on his own
   * canvas rather than in a slot, so the loop is woken for him: everything
   * else here is a style the browser draws without one.
   */
  private paintTabDrag() {
    this.ensureRunning();
    const children = this.tabSlotsEl.children as HTMLCollectionOf<HTMLElement>;
    const drag = this.tabDrag;
    for (let i = 0; i < children.length; i++) {
      const lifted = drag != null && drag.from === i;
      const c = slotCenter(drag ? drawnIndex(i, drag) : i);
      children[i].style.top = `${(lifted && drag ? drag.y : c.y) - DISC / 2}px`;
      children[i].classList.toggle("drag", lifted);
    }
  }

  /** The column as the copies on the other displays hear of it. */
  private restingTabSlots(): RestingState["tabSlots"] {
    const wearer = State.settings.tabCharacter === "automatic" ? null : State.settings.tabCharacter;
    const spec = (id: string) => {
      const task = this.tabTask(id);
      return task
        ? { id: task.id, color: task.color, state: task.state, emote: task.emote ?? null, miniEye: task.miniEye ?? null }
        : null;
    };
    const mascots = new Set(State.settings.tabMascots ?? []);
    return this.tabSlots().map((slot) => ({
      kind: slot.kind,
      id: "id" in slot ? slot.id : null,
      task: slot.kind === "character" ? spec(slot.id)
        : slot.kind === "mochi" && wearer ? spec(wearer)
        : slot.kind === "pinned" && mascots.has(slot.id) && tabHasMascot(slot.id) ? spec(slot.id)
        : null,
    }));
  }

  /** A click on the resting tab, window coordinates: the slot under it answers. */
  private tabClick(x: number, y: number) {
    const r = this.islandRect();
    const slots = this.tabSlots();
    const i = slotAt({ x: x - r.x, y: y - r.y }, slots.length);
    if (i == null) return;
    const slot = slots[i];
    switch (slot.kind) {
      case "mochi":
        this.openFromTab("overview");
        return;
      case "cue":
        if (FocusTimer.isEngaged) {
          this.openFromTab("timer");
        } else {
          this.openFromTab(null);
          Hydration.clearPrompt();
          this.setView("hydration");
        }
        return;
      case "character":
        this.openFromTab(null);
        this.openPill(slot.id);
        return;
      case "pinned":
        // The ones that only switch the view, and the pills, need the island
        // up first; the rest open panels of their own (`pressRingButton`).
        if (!edgeAction(slot.id) || slot.id === "timer" || slot.id === "hydration"
            || slot.id === "agenda" || slot.id === "chat" || slot.id === "jarvis") {
          this.openFromTab(null);
        }
        this.pressRingButton(slot.id);
        return;
      case "add":
        if (!this.pickerClosedByPress) this.setPickerOpen(!this.pickerOpen);
        return;
    }
  }

  /**
   * Opens the island from its tab, as a click on the resting bar does — by
   * hand, so leaving folds it back — then shows `view` if one is asked.
   *
   * The card is centred on the tab, so a slot near either end of a tall tab is
   * outside it, and the pointer that clicked is not on the card it opened.
   * `HoverGate` holds the card until the pointer has been on it; without that
   * the next poll read a leave and folded it at once.
   *
   * A card for writing to somebody waits for more than that: it stays until the
   * pointer has come to it and gone with nothing written, however long that
   * takes, and words on it hold it past then (`holdsCard`).
   */
  private openFromTab(view: IslandViewName | null) {
    if (!State.settings.enabled || this.away) return;
    this.setPickerOpen(false);
    this.fsm.requested();
    // Whatever was counting down was the card this one replaces.
    this.homeCollapseAt = null;
    if (view) this.setView(view);
    // `fsm.requested()` expands synchronously, through `onTransition`.
    if (State.mode === "expanded") this.hoverGate.afterClickOpen(State.isComposing);
  }

  /**
   * The card being written on starts waiting for the pointer again: it was just
   * addressed to somebody picked on it, or its words were taken back. Either
   * one can shrink the card out from under a pointer that has not gone
   * anywhere, and neither is the user leaving.
   */
  private waitForPointerAgain() {
    if (!State.isComposing) return;
    this.fsm.requested();
    this.homeCollapseAt = null;
    this.hoverGate.afterClickOpen(true);
  }

  /**
   * What is written on the card for writing to somebody. Words hold it, and pin
   * it against an Escape meant for another card; taken back to nothing, it goes
   * back to waiting for the pointer, as it did when it opened. Looking through
   * the emoji is writing too, before there is a word of it.
   */
  private noteDraft(words: string, choosing = false) {
    const had = this.draftHeld;
    this.draftHeld = words.length > 0 || choosing;
    State.isPinned = this.draftHeld;
    this.fsm.pinned = this.draftHeld;
    this.fsm.heldOpen = this.holdsOpen();
    if (had && !this.draftHeld) this.waitForPointerAgain();
  }

  // The card the "+" opens — IslandTabPickerView: everything the tab can
  // hold, a row each, with a tick for what is on it. Three groups, in the
  // order the column is built: what the tab is made of — Mochi, the cue, the
  // other characters — then the built-ins, then the pills. Untick a row and
  // the slot goes, which is what a right-click on it does; tick it and it
  // comes back where the order left it.

  /**
   * What the tab is made of, by slot key: the slots a right-click takes off
   * and this card puts back — `IslandTabPickerView.ownRows`.
   */
  private pickerOwn(): Slot[] {
    return [{ kind: "mochi" }, { kind: "cue" },
            ...this.tabCharacterIds().slice(0, MAX_CHARACTERS)
              .map((id): Slot => ({ kind: "character", id }))];
  }

  /** The rows, in the order the ring's "Add a button" menu offers them. */
  private pickerActions() {
    return EDGE_ACTIONS.filter((a) => tabCanPin(a.id)
      && (a.id !== "agenda" || State.settings.agendaEnabled) && (a.id !== "jarvis" || Jarvis.enabled));
  }

  private pickerPills() {
    return INTEGRATION_AGENTS.filter((p) => tabCanPin(p.id) && (p.id !== "integration_music" || State.media != null));
  }

  private pickerSizeNow() {
    return pickerSize(this.pickerOwn().length + this.pickerActions().length + this.pickerPills().length, 2);
  }

  private setPickerOpen(open: boolean) {
    if (this.pickerOpen === open) return;
    this.pickerOpen = open;
    if (open) this.buildPicker();
    this.pickerEl.classList.toggle("on", open);
    // The card hangs beside the tab, outside the dock windows: it needs the panel.
    this.updateWindowCollapsed();
    this.applyGeometry();
  }

  private buildPicker() {
    const pinned = new Set(State.settings.tabPinned ?? []);
    // One row: its mark, its name, and the tick that says it is on the tab.
    const shell = (name: string, on: boolean, mark: HTMLElement, onclick: () => void) => {
      const tick = svg("M5 12.5 L10 17.5 L19 7", 14, { fill: "none", stroke: 1.8 });
      tick.classList.add("tp-tick");
      return h("button", { class: on ? "tp-row pinned" : "tp-row", onclick },
        mark, h("span", { class: "tp-name", text: name }), tick);
    };
    const row = (action: string, name: string) =>
      // Jarvis is himself on the tab, so he is here.
      shell(name, pinned.has(action), action === "jarvis" ? jarvisSlot(16) : buildDisc(action, State.tasks),
            () => this.togglePinned(action));
    const away = new Set(State.settings.tabHidden ?? []);
    const rows: HTMLElement[] = [h("div", { class: "tp-head", text: t("On the tab") })];
    for (const slot of this.pickerOwn()) {
      const key = slotKey(slot);
      rows.push(shell(this.pickerOwnName(slot), !away.has(key),
                      this.pickerOwnMark(slot), () => this.toggleHidden(key)));
    }
    rows.push(h("div", { class: "tp-divider" }));
    for (const a of this.pickerActions()) rows.push(row(a.id, t(a.title)));
    rows.push(h("div", { class: "tp-divider" }));
    for (const p of this.pickerPills()) rows.push(row(p.id, t(p.name)));
    this.pickerEl.replaceChildren(...rows);
    pruneJarvis();
  }

  /**
   * What a row of the first group is called: Mochi by the character he is
   * wearing, the cue by what takes its slot — `IslandTabPickerView.ownTitle`.
   */
  private pickerOwnName(slot: Slot): string {
    if (slot.kind === "cue") return t("Timer and water");
    if (slot.kind === "character") return t(this.tabTask(slot.id)?.name ?? slot.id);
    const worn = State.settings.tabCharacter;
    return worn === "automatic" ? t("Mochi") : t(this.tabTask(worn)?.name ?? worn);
  }

  /** Whose face a row of the first group draws; the cue wears the clock it shares with the glass. */
  private pickerOwnMark(slot: Slot): HTMLElement {
    if (slot.kind === "cue") return buildDisc("timer", State.tasks);
    const id = slot.kind === "character" ? slot.id
      : State.settings.tabCharacter === "automatic"
        ? State.focusTask?.id ?? CLAUDE_CODE_PILL
        : State.settings.tabCharacter;
    const task = this.tabTask(id);
    const el = h("div", { class: "tp-mark" });
    if (task) el.append(createMiniBot(task, 16));
    return el;
  }

  /** Pinned at the end, in the order of pinning; unpinned wherever it was. */
  private togglePinned(action: string) {
    const list = State.settings.tabPinned ?? [];
    State.settings.tabPinned = list.includes(action) ? list.filter((a) => a !== action) : [...list, action];
    void Bridge.saveSettings(State.settings);
    this.buildPicker();
    State.notify();
  }

  /** A row of the first group: taken off the tab, or put back where the order left it. */
  private toggleHidden(key: string) {
    const away = State.settings.tabHidden ?? [];
    State.settings.tabHidden = away.includes(key) ? away.filter((k) => k !== key) : [...away, key];
    void Bridge.saveSettings(State.settings);
    this.buildPicker();
    State.notify();
  }

  /** Where the card goes, island-local: beside the tab, centred on the "+", inside the work area. */
  private pickerPlace(o: { x: number; y: number }): { x: number; y: number; w: number; h: number } | null {
    const dock = this.anchorGeom.dock;
    if (!dock || !this.pickerOpen) return null;
    const addAt = this.tabSlots().findIndex((slot) => slot.kind === "add");
    if (addAt < 0) return null;
    const size = this.pickerSizeNow();
    const reach = intersect({ x: 0, y: 0, w: PANEL_W, h: PANEL_H }, this.workInWindow());
    const within = { x: reach.x - o.x, y: reach.y - o.y, w: reach.w, h: reach.h };
    const p = pickerOrigin(addAt, size, dock.side === "right", within);
    return { x: p.x, y: p.y, w: size.w, h: size.h };
  }

  /** The open card in window coordinates, for the click-through rect. */
  private pickerRect(o: { x: number; y: number }): { x: number; y: number; w: number; h: number } | null {
    const p = this.pickerPlace(o);
    return p ? { x: o.x + p.x, y: o.y + p.y, w: p.w, h: p.h } : null;
  }

  private placePicker(rect: { x: number; y: number; w: number; h: number }) {
    const p = this.pickerPlace(rect);
    if (!p) return;
    const st = this.pickerEl.style;
    st.left = `${rect.x + p.x}px`;
    st.top = `${rect.y + p.y}px`;
    st.width = `${p.w}px`;
    st.height = `${p.h}px`;
  }

  private pointerInPicker(x: number, y: number): boolean {
    if (!this.pickerOpen) return false;
    const t = this.targetSize();
    const r = this.pickerRect(this.origin(t.w, t.h));
    return r != null && x >= r.x && x <= r.x + r.w && y >= r.y && y <= r.y + r.h;
  }

  // ── Carrying the island ─────────────────────────────────────────────────────
  //
  // Press the middle of an open card's header, the resting island, or a docked
  // tab's handle, and move: past 4 px the island folds into its resting bar
  // under the hand and goes with it (core/grab.ts, the Mac's IslandGrab). Rust
  // makes the window a surface over the whole display, letting every click
  // through, and the island and the zones are drawn on it where the pointer is
  // — across displays on Windows, where the surface follows the pointer; on
  // one output on Linux, where nothing outside it can be followed. Let go on a
  // zone and it snaps there, against a side and it docks there as a tab,
  // anywhere else and it stays where it was put; it glides into its spot and
  // then has its window back. A still press is the click it always was.
  //
  // On Windows Rust's poll reports the pointer on the surface (`onCursor`) and
  // puts the island down itself if the pointer-up never arrives. On Linux the
  // page's own events do all of it.

  /** Whether a press at `x`, `y` — window coords — can pick the island up: `canGrab`. */
  private canGrab(x: number, y: number, on: "island" | "handle"): boolean {
    if (!State.settings.enabled || this.fsm.state === "coucou" || this.lifting) return false;
    // On the walkthrough's surface: once it has shown all it was showing.
    if (this.carry) return this.carry.demo && this.carry.parked && !this.onScene && (on === "island" || this.form() === "tab");
    // The handle is only there while the tab rests.
    if (on === "handle") return State.mode !== "expanded" && formOf(this.anchorGeom) === "tab";
    if (State.mode !== "expanded") return true;
    // A half-written reply is never folded out from under its writer, and a
    // screen or the drop is not a card with a header to hold.
    if (this.holdsOpen() || isScreen(State.view) || NOT_CARRIED.has(State.view)) return false;
    // The middle of the header, which every card leaves empty: as wide as the
    // notch is on a Mac, and here the gap between the tabs and the icons.
    const rect = this.islandRect();
    const zone = headerZone(rect.w, NOTCH_W);
    const px = x - rect.x;
    const py = y - rect.y;
    return px >= zone.x && px < zone.x + zone.w && py >= zone.y && py < zone.y + zone.h;
  }

  /** A press: perhaps the click it always was, perhaps the start of a carry. */
  private press(e: PointerEvent, on: "island" | "handle") {
    if (e.button !== 0) return;
    if (this.picker.spendsPress()) return;
    // Being shown around: a click on it says nothing, and cuts nothing short.
    if (this.carry?.demo && !this.tour?.takes) return;
    Sound.resume();
    State.lastActivity = performance.now();
    this.clearWakeDwell();
    // Not opened here: which of the two this was is only known once it moves
    // or comes back up. The Mac has always opened on mouse-up.
    if (on === "island" && State.mode !== "expanded" && !this.carry) this.pendingClick = true;
    // A button on a resting tab is moved by dragging it, not carried: every
    // slot but the "+" is arranged by hand, and the tab is carried by its
    // handle, its shoulders or the "+". One button alone has nowhere to go,
    // so it carries.
    this.tabPress = null;
    const movable = on === "island" && !this.carry ? this.movableSlot(e.clientX, e.clientY) : null;
    if (movable != null || this.canGrab(e.clientX, e.clientY, on)) {
      if (movable != null) this.tabPress = { slot: movable, x: e.screenX, y: e.screenY };
      else this.gesture.press({ x: e.screenX, y: e.screenY });
      // Every move and the release, wherever the pointer goes.
      try {
        (e.currentTarget as Element).setPointerCapture(e.pointerId);
      } catch {
        // A pointer the page did not see go down (a synthetic one): nothing to keep.
      }
    }
    // Mochi's slap starts only from an open card, on his head. At rest the
    // whole island is what a press carries.
    if (on === "island" && State.mode === "expanded" && !this.gesture.isActive
        && this.isBotHit(e.clientX, e.clientY)) {
      this.cancelBotHover();
      this.engine.slap();
    }
  }

  private pointerMoved(e: PointerEvent) {
    if (this.tabPress) {
      this.tabDragMoved(e);
      return;
    }
    if (this.gesture.phase.kind === "pressed"
        && this.gesture.move({ x: e.screenX, y: e.screenY }) === "lift") {
      this.requestLift(e.clientX, e.clientY);
    }
    // From then on `onCursor` carries it: from the poll on Windows, from the
    // page's own events on Linux.
  }

  private pointerReleased(e: PointerEvent) {
    const clicked = this.pendingClick;
    this.pendingClick = false;
    if (this.finishTabDrag()) return;
    if (this.gesture.release() === "drop") {
      this.release(e.clientX, e.clientY);
      return;
    }
    if (clicked && State.mode !== "expanded") {
      // A dock: the slot under the press answers it.
      if (this.tabResting()) this.tabClick(e.clientX, e.clientY);
      else this.fsm.click();
    }
    this.pickerClosedByPress = false;
  }

  /**
   * The press went far enough. Rust makes the window the surface the island is
   * carried on before anything moves: `x`, `y` are the pointer in the window
   * it is leaving.
   *
   * The island is out of sight for that round trip. The window grows to the
   * whole display under it, and for a frame it is drawn at its old offsets in
   * a window that has moved to the display's corner — Mochi in the top left of
   * the screen, then back under the hand. The Mac's panel never has to change
   * size to be carried, so it never has to hide.
   */
  private requestLift(x: number, y: number) {
    // Taken off the walkthrough's surface, where it was at rest.
    const staged = this.carry?.demo ? this.carry : null;
    if (this.lifting || (this.carry && !staged)) return;
    this.picker.hide();
    const lifting: Lifting = { released: false, cancelled: false, dropped: null };
    this.lifting = lifting;
    // What the lift needs of the window the island is leaving, before it goes.
    const rect = this.islandRect();
    const from = { x: rect.x + rect.w / 2 - x, y: rect.y + rect.h / 2 - y };
    // A card shrinks into the bar under the hand, and so does a tab. A resting
    // bar is carried by wherever it was held, so it does not jump.
    const underHand = State.mode === "expanded" || this.form() === "tab";
    const offset = underHand ? { x: 0, y: 0 } : from;
    // Its window is a surface already: nothing is about to jump.
    if (staged) this.tour?.handTook();
    else document.documentElement.dataset.carrying = "lifting";
    // One frame with the island hidden, so the last one drawn in the old window
    // shows nothing where the window is about to be.
    requestAnimationFrame(() => void (async () => {
      const start = lifting.cancelled ? null
        : IS_TAURI ? await Bridge.startIslandDrag(offset.x, offset.y, x, y)
        : this.browserSurface(x, y);
      if (this.lifting === lifting) this.lifting = null;
      if (!start || lifting.cancelled) {
        // It cannot be picked up after all, or nothing holds it any more.
        if (start && IS_TAURI) void Bridge.abandonIslandDrag();
        if (!this.carry) {
          delete document.documentElement.dataset.carrying;
          // Whatever it asked of its window meanwhile, it asks for now.
          this.updateWindowCollapsed();
        }
        return;
      }
      this.lift(start, offset, from);
      if (lifting.dropped) this.land(lifting.dropped);
      else if (lifting.released) this.release(start.pointer.x, start.pointer.y);
    })());
  }

  /**
   * The surface is up: the island comes off the screen's edge and into the
   * hand — `lift` on the Mac. `from` is where its centre was from the pointer,
   * `offset` where it will be carried.
   */
  private lift(
    start: CarryStart, offset: { x: number; y: number }, from: { x: number; y: number }, demo = false,
  ) {
    // The press that would have opened the island on mouse-up is spent: it
    // turned into this instead.
    this.pendingClick = false;
    this.clearWakeDwell();
    this.cancelBotHover();
    this.botHovering = false;
    this.homeCollapseAt = null;
    const fromHidden = State.mode === "hidden";
    this.endTwin();
    this.carry = this.newCarry(start, offset, demo);
    // From where it was under the hand to where it is carried, on the spring
    // the card shrinks on.
    this.carryX.configure(OPEN_RESPONSE, OPEN_DAMPING);
    this.carryY.configure(OPEN_RESPONSE, OPEN_DAMPING);
    this.carryX.set(from.x);
    this.carryY.set(from.y);
    this.carryX.target = offset.x;
    this.carryY.target = offset.y;
    document.documentElement.dataset.carrying = "1";
    this.positionWakeStrip();
    // Whatever the machine thought the pointer was doing, it is now carrying
    // the island: no hover opens it, and no timer folds it away until it has
    // been put down.
    if (State.mode === "expanded") this.collapse();
    else if (fromHidden) this.fsm.reveal();
    this.wasInIsland = false;
    this.wasHovering = false;
    this.fsm.mouseLeft();
    this.fsm.cancelTimers();
    // The open spring, whichever way it is going: one motion from the card, or
    // the bar, into the bar in the hand.
    this.animateGeometry(false);
    // Out of hiding, the reveal has peeked already.
    if (!fromHidden && !this.silentNextReveal) Sound.play("peek");
    this.emote("happy");
    this.onSurface(start.screen);
    // Alt went down before the island was in the hand: this is where it counts.
    if (this.altDown && !demo) this.setAlt(this.carry, true);
    this.carryTo(start.pointer.x, start.pointer.y);
    // The tab's column and its snow are a resting tab's.
    this.dirty = true;
    this.applyGeometry();
  }

  private newCarry(start: CarryStart, offset: { x: number; y: number }, demo: boolean): Carry {
    // Picked up on the display the surface covers, or nobody can say where from.
    const home = start.from === start.screen.key ? { screen: start.screen, position: this.position } : null;
    // The walkthrough shows one Notchy, whatever displays the user keeps it on.
    const mode = demo ? "cursor" : State.settings.displayMode;
    const selection = new Set(demo ? [] : State.settings.displaySelection ?? []);
    return {
      phase: "carrying", offset, pointer: start.pointer, screen: start.screen,
      work: workOf(start.screen), zones: [], hot: null, form: "bar", settling: false,
      keys: start.keys, home, alt: false, homeward: null, demo, parked: false,
      twin: new CarryTwin(start.keys, home ? start.from : null, mode, selection, reducedMotion),
    };
  }

  /**
   * The surface covers this display now — at the lift, or because the pointer
   * crossed onto it (Windows): its zones, in its own coordinates. Where the
   * pointer was moves with it, through the physical pixels both displays
   * share, so the island does not jump while the next pointer is on its way.
   */
  onSurface(screen: ScreenInfo) {
    const c = this.carry;
    if (!c) return;
    const was = c.screen;
    if (was.key !== screen.key) {
      const rebase = (v: number, from: number, to: number) =>
        (from * was.scale + v * was.scale - to * screen.scale) / screen.scale;
      c.pointer = { x: rebase(c.pointer.x, was.x, screen.x), y: rebase(c.pointer.y, was.y, screen.y) };
    }
    c.screen = screen;
    c.work = workOf(screen);
    c.zones = dropZones({ w: screen.width, h: screen.height }, c.work, METRICS, RULES_PC);
    c.hot = null;
    const home = this.homeRect(c);
    if (home) this.twinLayer.moveHome(home);
    if (c.phase === "carrying" && !c.parked) this.buildZones();
    this.ensureRunning();
  }

  /** Every move of a carry: the island goes with the pointer, and the zone under it lights up. */
  private carryTo(x: number, y: number) {
    const c = this.carry;
    if (!c || c.phase !== "carrying" || c.parked) return;
    c.pointer = { x, y };
    // Mochi's eyes, which the hover would have kept current.
    State.mouse = { x, y };
    // Split in two over a display that has one: nowhere to put it down there,
    // so no zones, and it lies back down in the hand.
    const lands = c.twin.lands(c.screen.key);
    let hot = lands ? zoneAt({ x, y }, c.zones) : null;
    // A hand on the edge of a side strip went in and out of it, and the island
    // stood up and lay down with every pixel: standing, it stays up a little
    // past the strip it is over.
    if (lands && c.form === "tab" && hot?.kind.type !== "dock") {
      hot = c.zones.find((z) => z.kind.type === "dock"
        && x >= z.rect.x - DOCK_STICK && x <= z.rect.x + z.rect.w + DOCK_STICK
        && y >= z.rect.y - DOCK_STICK && y <= z.rect.y + z.rect.h + DOCK_STICK) ?? hot;
    }
    // Over a side, the carried bar stands up as the tab it would dock as — or
    // lies back down. Same spring, so it reads as one thing turning.
    const next: Form = hot?.kind.type === "dock" ? "tab" : "bar";
    if (next !== c.form) {
      c.form = next;
      this.animateGeometry(false);
    }
    c.hot = hot;
    this.syncZones();
    this.ensureRunning();
  }

  /**
   * Let go. `x`, `y` are the pointer on the surface, which only Linux and the
   * browser need: Windows reads its own cursor. Rust says where it landed with
   * "island-dropped" as well as in its answer, and `land` takes whichever
   * comes first.
   */
  private release(x: number, y: number) {
    if (this.lifting) {
      this.lifting.released = true;
      return;
    }
    const c = this.carry;
    if (!c || c.phase !== "carrying" || c.demo) return;
    if (IS_TAURI) {
      void Bridge.endIslandDrag(this.pageCursor ? { x, y } : null).then((d) => {
        if (d) this.land(d);
      });
    } else {
      this.land(this.browserDrop(x, y));
    }
  }

  /**
   * Put down: Rust has stored where — `drop` on the Mac. It glides from where
   * it was let go into its spot, on the surface it was carried on, and once it
   * is still the window is the island's again (`settleCarry`).
   */
  land(d: Dropped) {
    if (this.lifting && !this.carry) {
      this.lifting.dropped = d;
      return;
    }
    const c = this.carry;
    if (!c || c.phase === "landing") return;
    // The poll's button can put it down before the page heard the pointer-up.
    if (!c.demo) this.gesture.cancel();
    this.pendingClick = false;
    c.phase = "landing";
    this.hideZones();
    if (d.home) {
      this.flyHome(c, d);
      if (!c.demo) this.tour?.returned();
      return;
    }
    // Just put down, it stays shut under the hand that put it there until that
    // hand has left it once.
    this.hoverGate.afterDrop();
    Sound.play("approve");
    // The display it came down on, and its spot there: corners, form, where
    // the window goes. Taken from the drop itself: the settings Rust has just
    // saved are on their way too, and need not arrive first.
    // The walkthrough's are stored nowhere: they last as long as it does.
    if (!c.demo) {
      State.settings.displayPositions = { ...State.settings.displayPositions, [d.screen.key]: d.position };
    }
    if (this.tour?.holdsStage) this.stageSpot = { key: d.screen.key, position: d.position };
    this.setScreen(d.screen);
    c.form = formOf(this.anchorGeom);
    this.animateGeometry(false);
    if (d.copied) {
      this.kickUntil = performance.now() + COPIED_KICK_MS + KICK_MS;
      window.setTimeout(() => this.kick(), COPIED_KICK_MS);
    }
    if (!c.demo) {
      this.tour?.dropped(d.screen.key, d.position, d.copied);
      // Once it has settled, which displays it is on: one click each.
      window.setTimeout(() => void this.offerMap(d.screen.key), MAP_AFTER_DROP_MS);
    }
    if (!d.glide) {
      this.settleCarry();
      return;
    }
    // The pointer stays where it let go, and the island springs from there
    // into the spot it will rest in.
    const rest = restingRect(d.position, { w: c.screen.width, h: c.screen.height }, c.work, METRICS, RULES_PC);
    this.carryX.configure(OPEN_RESPONSE, OPEN_DAMPING);
    this.carryY.configure(OPEN_RESPONSE, OPEN_DAMPING);
    this.carryX.target = rest.x + rest.w / 2 - c.pointer.x;
    this.carryY.target = rest.y + rest.h / 2 - c.pointer.y;
    this.ensureRunning();
  }

  // ── Two at once: Alt, and going back ────────────────────────────────────────
  //
  // Alt with the island in the hand splits it in two — core/carryTwin.ts says
  // what may land where, core/mitosis.ts how the halves part and join, and
  // island/twin.ts draws them. Escape, or a copy let go where there is one
  // already, flies back to where it was picked up and nothing is stored.

  /** Alt, as Rust's poll last read it: it can go down before the island is in the hand. */
  private altDown = false;

  /** Alt went down or came up during a carry. */
  carryAlt(alt: boolean) {
    this.altDown = alt;
    const c = this.carry;
    if (!c || c.demo || c.phase !== "carrying") return;
    this.setAlt(c, alt);
    this.carryTo(c.pointer.x, c.pointer.y);
  }

  private setAlt(c: Carry, alt: boolean) {
    c.alt = alt;
    const was = c.twin.alt(alt, performance.now());
    if (was === "joined") void Bridge.splitIslandDrag(false, null);
    if (was !== "split" || !c.home) return;
    Sound.play("pop");
    void Bridge.splitIslandDrag(true, c.home.position);
    const rect = this.homeRect(c);
    if (!rect) return;
    const { screen, position } = c.home;
    const work = workOf(screen);
    const box = (r: Rect) => ({ x: r.x, y: r.y, width: r.w, height: r.h });
    this.twinLayer.begin({
      rect,
      anchor: anchorFor(position, work.w, work.h),
      layout: {
        key: screen.key, position, live: false, work: box(work), rest: box(this.restingAt(screen, position)),
        screen: { width: screen.width, height: screen.height },
      },
    }, this.resting());
    this.restingSent = "";
    this.publishResting();
    this.ensureRunning();
  }

  /** Escape, from this page's own keyboard: Rust reads the key where the page cannot. */
  private cancelCarry() {
    const c = this.carry;
    if (!c || c.demo || c.phase !== "carrying") return;
    if (IS_TAURI) void Bridge.cancelIslandDrag().then((d) => { if (d) this.land(d); });
    else if (c.home) this.land({ position: c.home.position, screen: c.home.screen, glide: true, home: true, copied: false });
  }

  /** The island at rest at `position` on `screen`, in that display's own logical px. */
  private restingAt(screen: ScreenInfo, position: string): Rect {
    const spot = restingRect(position, { w: screen.width, h: screen.height }, workOf(screen), METRICS, RULES_PC);
    const { w, h } = islandSize("compact", "overview", 0, "automatic", 0, false, false, 0, undefined,
                                formOf(anchorFor(position, screen.workWidth, screen.workHeight)), this.tabSlotCount());
    return { x: spot.x + (spot.w - w) / 2, y: spot.y + (spot.h - h) / 2, w, h };
  }

  /** Where it was picked up, on whichever display the surface covers by now. */
  private homeRect(c: Carry): Rect | null {
    if (!c.home) return null;
    const { screen: s, position } = c.home;
    const r = this.restingAt(s, position);
    if (s.key === c.screen.key) return r;
    const k = s.scale / c.screen.scale;
    return { x: (s.x + r.x) * k - c.screen.x, y: (s.y + r.y) * k - c.screen.y, w: r.w * k, h: r.h * k };
  }

  /** What is in the hand flies back to where it was picked up — `goHome` on the Mac. */
  private flyHome(c: Carry, d: Dropped) {
    const now = performance.now();
    this.hideMark();
    if (d.screen.key !== c.screen.key) this.onSurface(d.screen);
    // Back where it was, it stays shut under the hand until that has left it.
    this.hoverGate.afterDrop();
    const from = blobOf(this.islandRect());
    const to = this.homeRect(c) ?? this.restingAt(d.screen, d.position);
    c.homeward = { from, to, joins: c.twin.isSplit };
    c.form = formOf(this.anchorGeom);
    this.animateGeometry(false);
    c.twin.goHome(now);
    this.ensureRunning();
  }

  /**
   * A frame of a carry that is not only following the pointer: the flight home
   * moves the island itself, and both halves feel the neck snap and the join.
   */
  private carryFrame(c: Carry, now: number) {
    if (c.homeward) {
      const { from, to } = c.homeward;
      const r = rectOf(homeward(c.twin.progress(now) ?? 1, from, blobOf(to)).half);
      this.width.jump(r.w);
      this.height.jump(r.h);
      this.carryX.set(r.x + r.w / 2 - c.pointer.x);
      this.carryY.set(r.y + r.h / 2 - c.pointer.y);
    }
    for (const event of c.twin.tick(now)) if (event === "kick") this.kick();
    if (c.homeward && !c.twin.flight) {
      c.homeward = null;
      this.endTwin();
      this.kick();
    }
  }

  /** The other half, the neck, and what is said about them. After the island has been placed. */
  private drawTwin(c: Carry, now: number) {
    const hand = this.islandRect();
    const over = c.screen.key;
    const f = c.twin.flight;
    if (f) {
      const home = c.homeward?.to ?? this.homeRect(c);
      if (home) {
        const frame = flightFrame(f, c.twin.progress(now) ?? 1, c.homeward?.from ?? blobOf(hand), blobOf(home));
        this.twinLayer.fly(f, frame, hand, c.homeward?.joins ?? false);
      }
    } else if (c.twin.isSplit && c.home?.screen.key === over) this.twinLayer.stand();
    else this.twinLayer.hide();
    const carrying = c.phase === "carrying" && !c.parked;
    const can = carrying && c.twin.isSplit && c.twin.lands(over);
    this.twinLayer.mark(can, can, carrying ? c.twin.hint(over, c.alt, this.tour?.holdsStage ?? false) : null, hand, c.screen);
    this.root.classList.toggle("stray", carrying && c.twin.stray(over));
  }

  private endTwin() {
    this.twinLayer.end();
    this.root.classList.remove("stray");
  }

  private kick() {
    if (reducedMotion()) return;
    this.kickUntil = performance.now() + KICK_MS;
    this.islandEl.animate(KICK, { duration: KICK_MS });
    // The tab's column is its own element: it jolts about the island's middle.
    const r = this.islandRect();
    this.tabSlotsEl.style.transformOrigin =
      `${r.x + r.w / 2 - this.tabSlotsEl.offsetLeft}px ${r.y + r.h / 2 - this.tabSlotsEl.offsetTop}px`;
    this.tabSlotsEl.animate(KICK, { duration: KICK_MS });
    this.twinLayer.jolt(KICK, KICK_MS);
    this.ensureRunning();
  }

  /** The glide is over: the window becomes the island's again, at its new spot. */
  private settleCarry() {
    const c = this.carry;
    if (!c || c.settling) return;
    c.settling = true;
    // The walkthrough goes on: the window stays a surface.
    if (this.tour?.holdsStage) {
      this.backOnStage(c);
      return;
    }
    const fold = this.fold();
    const collapsed = fold !== "panel";
    // Landed somewhere the hand is not: it has left already. Collapsed, no
    // frame of the poll is there to say so as it does on the Mac — only the
    // page's own events, which a window the pointer never enters never has.
    // The walkthrough's pointer was nobody's: the page knows where the real one is.
    const r = this.islandRect();
    const under = c.demo ? this.islandEl.matches(":hover") : c.pointer.x >= r.x - ENTER_MARGIN && c.pointer.x <= r.x + r.w + ENTER_MARGIN
      && c.pointer.y >= r.y - ENTER_MARGIN && c.pointer.y <= r.y + r.h + ENTER_MARGIN;
    if (!under) this.hoverGate.hovering(false);
    const done = () => {
      if (this.carry !== c) return;
      // The window first, then what is drawn inside it — the order the
      // collapse keeps, for the same reason.
      this.collapsed = collapsed;
      this.windowFold = fold;
      this.dropCarry();
      this.landedAt = performance.now();
      // Nothing touched the hide countdown while it was carried.
      if (!this.fsm.alwaysVisible) this.fsm.mouseLeft();
      // A card that arrived mid-carry waited for it to land.
      const pending = this.pendingCarryView;
      this.pendingCarryView = null;
      if (pending) this.alert(pending);
    };
    if (IS_TAURI) void Bridge.settleIslandDrag(collapsed).then(done);
    else done();
  }

  /**
   * A carry that cannot finish — the island switched off, the displays changed
   * under it: it goes back where it was, and Rust has put the window back.
   */
  abandonCarry() {
    if (this.lifting) this.lifting.cancelled = true;
    // The walkthrough with it, which asks for this again as it goes.
    const tour = this.tour;
    if (tour?.holdsStage) {
      tour.abort();
      return;
    }
    const staged = this.carry?.demo || this.stageSpot != null;
    this.stageSpot = null;
    this.demoPress = null;
    if (!this.carry) return;
    this.gesture.cancel();
    this.dropCarry();
    if (staged && this.stageHome) this.setScreen(this.stageHome);
  }

  /** Drawn in its own window again, whatever ended the carry. */
  private dropCarry() {
    this.carry = null;
    this.hideZones();
    this.hideMark();
    this.endTwin();
    delete document.documentElement.dataset.carrying;
    // Rust hit-tests a rect it was last given before the carry: give it the
    // one that is true now.
    this.pushedRect = { x: -1, y: -1, w: -1, h: -1 };
    this.positionWakeStrip();
    this.animateGeometry(false);
    this.applyGeometry();
    // Whatever the island asked of its window meanwhile, it asks for now.
    this.updateWindowCollapsed();
    State.notify();
  }

  /** The zones on the surface, one box each — `IslandDropZonesView`. */
  private buildZones() {
    const c = this.carry;
    if (!c) return;
    for (const el of [...this.zonesEl.querySelectorAll(".drop-zone")]) el.remove();
    for (const z of c.zones) {
      const el = h("div", { class: "drop-zone" });
      el.style.left = `${z.rect.x}px`;
      el.style.top = `${z.rect.y}px`;
      el.style.width = `${z.rect.w}px`;
      el.style.height = `${z.rect.h}px`;
      this.zonesEl.append(el);
    }
    // Faded in as the Mac fades its panel in, and gone at once when let go.
    requestAnimationFrame(() => {
      this.zonesLit = this.carry?.phase === "carrying" && !this.carry.parked;
      if (this.zonesLit) this.syncZones();
    });
    this.syncZones();
  }

  private zonesLit = false;

  /** The lit zone, and where the island would land in it. */
  private syncZones() {
    const c = this.carry;
    if (!c) return;
    const boxes = this.zonesEl.querySelectorAll<HTMLElement>(".drop-zone");
    c.zones.forEach((z, i) => boxes[i]?.classList.toggle("hot", z === c.hot));
    this.zonesEl.classList.toggle("on", this.zonesLit && c.twin.lands(c.screen.key));
    this.aimMark(c);
  }

  /**
   * The outline of where the island would land. It is there from the moment the
   * pointer comes to a place, and never travels from one to the next; along a
   * side it follows the hand.
   */
  private aimMark(c: Carry) {
    const hot = c.hot;
    if (!hot) {
      this.hideMark();
      return;
    }
    const tab = hot.kind.type === "dock";
    let rect = hot.landing;
    if (tab && c.work.h > 0) {
      // A side lands where the pointer is along it, not at its middle.
      const half = METRICS.tabH / 2;
      const cy = Math.min(Math.max(c.pointer.y, c.work.y + half), c.work.y + c.work.h - half);
      const tall = tabHeightFor(this.tabSlotCount());
      rect = { ...rect, y: cy - tall / 2, h: tall };
    }
    const bezel: Bezel | null = hot.kind.type === "dock" ? hot.kind.side
      : squareEdge(anchorFor(hot.kind.name, c.work.w, c.work.h));
    const place = tab ? String(bezel) : `${rect.x},${rect.y}`;
    const st = this.landingEl.style;
    if (this.mark?.place !== place) {
      st.transition = "none";
      this.landingEl.classList.remove("on");
      this.landingPath.setAttribute("d", tab
        ? outlinePath(rect.w, rect.h, bezel === "right")
        : islandOutlineD(bezel, rect.w, rect.h, ROUNDED_CORNER, true));
    }
    this.mark = { rect, tab, bezel, place };
    st.left = `${rect.x}px`;
    st.top = `${rect.y}px`;
    if (st.transition) {
      this.landingEl.getBoundingClientRect();
      st.transition = "";
    }
    this.landingEl.classList.add("on");
  }

  /**
   * It thins out as the island closes on it, and is gone before the two touch:
   * there is only ever one island to look at. The spring that lands the island
   * takes it the rest of the way.
   */
  private drawMark() {
    const m = this.mark;
    if (!m) return;
    const r = this.islandRect();
    const away = Math.hypot(r.x + r.w / 2 - m.rect.x - m.rect.w / 2, r.y + r.h / 2 - m.rect.y - m.rect.h / 2)
      + 0.25 * Math.abs(r.w - m.rect.w);
    const k = clamp((away - 8) / 60, 0, 1);
    this.landingPath.style.opacity = String(0.55 * k * k * (3 - 2 * k));
  }

  private hideMark() {
    this.mark = null;
    this.landingEl.classList.remove("on");
  }

  private hideZones() {
    this.zonesLit = false;
    this.zonesEl.classList.remove("on");
    for (const el of [...this.zonesEl.querySelectorAll(".drop-zone")]) el.remove();
  }

  /**
   * Outside Tauri (`npm run dev`, the preview harnesses) there is no Rust to
   * make a surface, and the page is one already: its viewport is the display.
   */
  private browserSurface(x: number, y: number): CarryStart {
    const displays = browserDisplays(this.deskKey());
    const on = displays.find((d) => d.key === this.screenKey) ?? displays[0]!;
    return { screen: screenOf(on), pointer: { x, y }, from: on.key, keys: displays.map((d) => d.key) };
  }

  /** The first display of a browser's desk is the page as it began. */
  private deskKey(): string {
    return this.browserKey ??= this.screenKey;
  }

  private browserKey: string | null = null;

  /** Where a browser's carry lands, by the rule Rust stores it with. */
  private browserDrop(x: number, y: number): Dropped {
    const c = this.carry!;
    const home = { glide: true, home: true, copied: false };
    if (!c.twin.lands(c.screen.key) && c.home) return { ...c.home, ...home };
    const position = this.spotUnder(c, x, y);
    State.settings.displayPositions = { ...State.settings.displayPositions, [c.screen.key]: position };
    return { position, screen: c.screen, glide: true, home: false, copied: c.twin.isSplit };
  }

  /** Where the island lands, let go with the pointer at `x`, `y`: `finish_carry`'s own rule. */
  private spotUnder(c: Carry, x: number, y: number): string {
    return dropPosition(
      { x, y }, { x: x + c.offset.x, y: y + c.offset.y },
      { w: c.screen.width, h: c.screen.height }, c.work, METRICS, RULES_PC,
    );
  }

  // ── On the walkthrough's surface ────────────────────────────────────────────
  //
  // `DragTour` (island/dragTour.ts) moves the island by what follows, on the
  // surface a carry has, which it keeps from its first step to its last. In
  // between it is at rest there (`Carry.parked`), drawn as it is in its own
  // window. Points are in physical pixels: the one space every display shares.
  // IslandWindowController's own "The walkthrough".

  tour: DragTour | null = null;
  /** Where the island rests on it, which is stored nowhere. */
  private stageSpot: { key: string; position: string } | null = null;
  /** The display its window goes back to. */
  private stageHome: ScreenInfo | null = null;
  /** Where the pointer nobody holds went down. */
  private demoPress: Point | null = null;
  /** The surface is on its way over another display. */
  private crossing: Promise<void> | null = null;

  startTour() {
    void DragTour.start(this);
  }

  /** Not while it is saying hello, in a hand, or held open by something half-written. */
  get tourMayStart(): boolean {
    return State.settings.enabled && this.fsm.state !== "coucou" && !this.carry && !this.lifting
      && !this.holdsOpen() && !(State.mode === "expanded" && isScreen(State.view)) && !UploadSeq.isActive;
  }

  /** Wayland has no surface over a second output to go on to. */
  get tourCrosses(): boolean {
    return !IS_TAURI || !this.pageCursor;
  }

  tourDisplays(): Promise<AttachedDisplay[] | null> {
    return IS_TAURI ? Bridge.displays() : Promise.resolve(browserDisplays(this.deskKey()));
  }

  async takeStage(): Promise<string | null> {
    if (State.mode === "expanded") this.collapse();
    else if (State.mode === "hidden") this.reveal({ silent: true });
    const lifting: Lifting = { released: false, cancelled: false, dropped: null };
    this.lifting = lifting;
    document.documentElement.dataset.carrying = "lifting";
    // One frame with the island hidden, as `requestLift` has it.
    await new Promise((done) => requestAnimationFrame(done));
    const start = lifting.cancelled ? null : await this.askForStage(true);
    if (this.lifting === lifting) this.lifting = null;
    if (!start || lifting.cancelled) {
      if (start && IS_TAURI) void Bridge.abandonIslandDrag();
      delete document.documentElement.dataset.carrying;
      this.updateWindowCollapsed();
      return null;
    }
    this.park(start);
    return start.screen.key;
  }

  private askForStage(alone: boolean): Promise<CarryStart | null> {
    return IS_TAURI ? Bridge.stageIsland(alone) : Promise.resolve(this.browserSurface(0, 0));
  }

  /** At rest on the surface, exactly where it rested in its own window. */
  private park(start: CarryStart) {
    const { screen } = start;
    if (this.stageSpot?.key !== screen.key) this.stageSpot = { key: screen.key, position: this.position };
    this.stageHome = screen;
    this.endTwin();
    const c: Carry = { ...this.newCarry(start, { x: 0, y: 0 }, true), parked: true };
    this.carry = c;
    document.documentElement.dataset.carrying = "1";
    this.setScreen(screen);
    c.home = { screen, position: this.position };
    this.positionWakeStrip();
    this.clearWakeDwell();
    this.cancelBotHover();
    this.botHovering = false;
    this.homeCollapseAt = null;
    this.wasInIsland = false;
    this.wasHovering = false;
    this.fsm.mouseLeft();
    this.fsm.cancelTimers();
    this.pushedRect = { x: -1, y: -1, w: -1, h: -1 };
    this.animateGeometry(false);
    this.dirty = true;
    this.applyGeometry();
    this.ensureRunning();
  }

  /** A landing is over, and the walkthrough goes on: at rest where it came down. */
  private backOnStage(c: Carry) {
    if (c.demo) {
      c.settling = false;
      c.homeward = null;
      c.phase = "carrying";
      c.parked = true;
      c.offset = { x: 0, y: 0 };
      this.carryX.set(0);
      this.carryY.set(0);
      if (!c.twin.isSplit) {
        // One again: whatever comes next begins from here.
        const fresh = this.newCarry(
          { screen: c.screen, pointer: c.pointer, from: c.screen.key, keys: c.keys }, c.offset, true);
        c.twin = fresh.twin;
        c.home = fresh.home;
        c.alt = false;
      }
      this.animateGeometry(false);
      this.dirty = true;
      this.applyGeometry();
      return;
    }
    // A real hand put it down: Rust makes the surface again around where it is
    // now. Once they have it as they want it, what they see is what they have.
    void this.askForStage(this.tour?.phase !== "done").then((start) => {
      if (this.carry !== c) return;
      if (start && this.tour?.holdsStage) this.park(start);
      else this.tour?.abort();
    });
  }

  leaveStage() {
    this.stageSpot = null;
    this.demoPress = null;
    const c = this.carry;
    if (!c?.demo) return;
    c.phase = "landing";
    c.settling = false;
    this.applyPosition(this.livePosition());
    this.hoverGate.afterDrop();
    this.settleCarry();
  }

  tourGiveUp() {
    if (IS_TAURI) void Bridge.abandonIslandDrag();
    this.abandonCarry();
  }

  private localTo(screen: ScreenInfo, p: Point): Point {
    return { x: p.x / screen.scale - screen.x, y: p.y / screen.scale - screen.y };
  }

  tourKeep(look: Point | null) {
    const c = this.carry;
    if (!c?.demo) return;
    // Nothing folds it away, and a card that opens itself waits (`alert`).
    this.fsm.cancelTimers();
    this.homeCollapseAt = null;
    if (State.mode === "hidden") this.reveal({ silent: true });
    else if (State.mode === "expanded" && !this.onScene) this.collapse();
    if (look) State.mouse = this.localTo(c.screen, look);
    this.ensureRunning();
  }

  sceneWrites() {
    this.openFromTab("direct");
  }

  sceneEdge(action: string): Element | null {
    return this.ring.find((b) => b.button.action === action)?.el ?? null;
  }

  tourPress(at: Point) {
    this.demoPress = at;
  }

  tourMove(at: Point, key: string) {
    const c = this.carry;
    if (!c?.demo || c.phase !== "carrying") return;
    const p = this.localTo(c.screen, at);
    if (c.parked) {
      const down = this.demoPress;
      if (!down || Math.hypot(at.x - down.x, at.y - down.y) < THRESHOLD * c.screen.scale) return;
      const rect = this.islandRect(), press = this.localTo(c.screen, down);
      const from = { x: rect.x + rect.w / 2 - press.x, y: rect.y + rect.h / 2 - press.y };
      this.lift({ screen: c.screen, pointer: p, from: c.screen.key, keys: c.keys },
                this.form() === "tab" ? { x: 0, y: 0 } : from, from, true);
      return;
    }
    if (key !== c.screen.key && !this.crossing) void this.crossTo(key);
    this.carryTo(p.x, p.y);
  }

  /** The surface goes on to another display, and the island with it, where it is. */
  private crossTo(key: string): Promise<void> {
    return this.crossing ??= (async () => {
      const desk = IS_TAURI ? null : browserDisplays(this.deskKey()).find((d) => d.key === key);
      const screen = IS_TAURI ? await Bridge.stageIslandOn(key) : desk ? screenOf(desk) : null;
      if (screen && this.carry?.demo) this.onSurface(screen);
    })().finally(() => {
      this.crossing = null;
    });
  }

  tourOption(down: boolean) {
    const c = this.carry;
    if (c?.demo && c.phase === "carrying" && !c.parked && down !== c.alt) this.setAlt(c, down);
  }

  async tourRelease(): Promise<void> {
    this.demoPress = null;
    await this.crossing;
    const c = this.carry;
    if (!c?.demo || c.phase !== "carrying" || c.parked) return;
    if (!c.twin.lands(c.screen.key)) {
      await this.tourEscape();
      return;
    }
    this.land({
      position: this.spotUnder(c, c.pointer.x, c.pointer.y), screen: c.screen,
      glide: true, home: false, copied: c.twin.isSplit,
    });
  }

  async tourEscape(): Promise<void> {
    this.demoPress = null;
    await this.crossing;
    const c = this.carry;
    if (!c?.demo || c.phase !== "carrying" || c.parked || !c.home) return;
    await this.joinTwin(c);
    if (c.screen.key !== c.home.screen.key) await this.crossTo(c.home.screen.key);
    if (this.carry === c) this.land({ ...c.home, glide: true, home: true, copied: false });
  }

  private async joinTwin(c: Carry) {
    if (c.twin.isSplit && IS_TAURI) await Bridge.splitIslandDrag(false, null);
  }

  async tourPlace(key: string, position: string): Promise<void> {
    await this.crossing;
    const c = this.carry;
    if (!c?.demo || c.phase !== "carrying") return;
    if (c.parked && !c.twin.isSplit && c.screen.key === key && this.position === position) return;
    this.demoPress = null;
    // From where it is, in the hand or at rest, with the hand gone.
    const r = this.islandRect();
    c.pointer = { x: r.x + r.w / 2, y: r.y + r.h / 2 };
    c.offset = { x: 0, y: 0 };
    this.carryX.set(0);
    this.carryY.set(0);
    c.form = this.form();
    c.parked = false;
    c.phase = "landing";
    c.settling = false;
    this.hideZones();
    if (c.screen.key !== key) await this.crossTo(key);
    if (this.carry !== c) return;
    if (c.screen.key !== key) {
      this.tour?.abort();
      return;
    }
    // Two of it: the one that comes back joins the one that stayed.
    const to = c.twin.isSplit && c.home?.screen.key === key ? c.home.position : position;
    void this.joinTwin(c);
    c.home = { screen: c.screen, position: to };
    this.stageSpot = { key, position: to };
    this.setScreen(c.screen);
    this.flyHome(c, { position: to, screen: c.screen, glide: true, home: true, copied: false });
  }

  get tourSpot(): { key: string; position: string } {
    return { key: this.carry?.screen.key ?? this.screenKey, position: this.stageSpot?.position ?? this.position };
  }

  get tourIsStill(): boolean {
    const c = this.carry;
    return c != null && c.demo && c.parked && !this.lifting && !this.crossing && !c.twin.flight
      && !this.width.animating && !this.height.animating && performance.now() >= this.kickUntil;
  }

  get tourIsFlying(): boolean {
    return this.lifting != null || this.crossing != null || (this.carry?.demo === true && this.carry.phase === "landing");
  }

  get tourIsCarrying(): boolean {
    return this.carry != null && !this.carry.demo;
  }

  get tourIsTab(): boolean {
    return this.form() === "tab";
  }

  get tourIsTwinned(): boolean {
    return this.carry?.demo === true && this.carry.twin.isSplit;
  }

  get tourBody(): Rect {
    const r = this.islandRect();
    const s = this.carry?.screen;
    if (!s) return r;
    return { x: (s.x + r.x) * s.scale, y: (s.y + r.y) * s.scale, w: r.w * s.scale, h: r.h * s.scale };
  }

  tourHop() {
    this.engine.react(true);
    this.ensureRunning();
  }

  tourDraw(dt: number, at: Point, pressed: boolean) {
    const s = this.carry?.screen ?? this.stageHome;
    if (!s) return;
    this.tourStage.frame(dt, this.localTo(s, at), pressed,
                         this.held ? { rect: this.islandRect(), isTab: this.form() === "tab" } : null, s.width);
  }

  tourPaper() {
    const r = this.islandRect();
    this.tourStage.confetti({ x: r.x + r.w / 2, y: r.y + r.h / 2 });
  }

  /** Low on the display it takes place on, and staying there while the surface is somewhere else. */
  tourCaption(at: { key: string; rect: Rect } | null, state: CaptionState | null) {
    if (at && state) this.asides.show("tour", at.key, at.rect, state);
    else this.asides.hide("tour");
  }

  // ── Which displays ──────────────────────────────────────────────────────────
  //
  // The map beside an island that has just been put down, and the menu of a
  // right click: island/displayPicker.ts.

  /** What stands beside the island, whatever it is, answers here. */
  private readonly asides = new Asides((kind, name) => this.asidePressed(kind, name));

  readonly picker: DisplayPicker = new DisplayPicker(this.asides, {
    displays: () => this.tourDisplays(),
    restOn: (d, position) => this.restingAt(screenOf(d), position),
    mapFits: () => State.settings.enabled && State.mode !== "expanded" && !this.carry && !this.lifting && !this.tour,
    choose: ({ mode, selection }) => {
      State.settings = { ...State.settings, displayMode: mode, displaySelection: [...selection] };
      void Bridge.saveSettings(State.settings);
      this.applySettings();
    },
    moreOptions: () => {
      // The displays are in Island > Behavior: its own tab, under its own name
      // (settings/panes/island.ts).
      try { localStorage.setItem("islandTab", "behavior"); } catch { /* private mode */ }
      void Bridge.openSettingsWindow("island");
    },
    hearsElsewhere: () => !IS_TAURI || !this.pageCursor,
  });

  /** The glide goes on a little longer than that some of the time: then as soon as it is over. */
  private async offerMap(key: string) {
    for (const until = performance.now() + 2000; this.carry?.phase === "landing" && performance.now() < until;) {
      await new Promise((done) => window.setTimeout(done, 50));
    }
    if (this.screenKey === key) await this.picker.showMap(key);
  }

  asidePressed(kind: AsideKind, name: string) {
    if (kind === "tour") this.tour?.press(name as CaptionButton);
    else this.picker.press(kind, name);
  }

  /** A right click anywhere the island can be picked up by offers the displays it can be on. */
  private rightClick(x: number, y: number): boolean {
    if (this.tour) return false;
    if (this.tabRightClick(x, y)) return true;
    if (this.gesture.isActive || this.carry || !this.canGrab(x, y, "island")) return false;
    this.clearWakeDwell();
    this.cancelBotHover();
    // From the island in its window to the island on its display.
    const r = this.islandRect(), a = this.anchorGeom;
    const o = panelOrigin(this.position, this.screenSize, this.screenWork, METRICS, RULES_PC);
    void this.picker.showMenu(this.screenKey, {
      x: o.x + islandX(a, r.w) + x - r.x, y: o.y + islandY(a, r.h) + y - r.y,
    });
    return true;
  }

  /**
   * The pointer arrived while the window is collapsed.
   *
   * The only ear the island has there: a collapsed window has parked the cursor
   * poll, which is where every other hover comes from, so without this a
   * resting Mochi could be pointed at all day and never answer.
   */
  private wakeFromDom() {
    // Off, the window is hidden and none of this is on screen at all. The guard
    // is for the compositor that ignores hide() anyway — this listener firing
    // is precisely how the old Pause was undone by a stray mouse.
    if (!State.settings.enabled) return;
    // In standby the window is there but deaf: only a message reopens the
    // island. Rust stops handing it the mouse at all (refresh_click_through);
    // this is the half that holds where the window still delivers events — and
    // `asleepFor` is where the two agree on what standby even applies to.
    if (asleepFor(State.settings.standby, State.settings.alwaysVisible)) return;
    // Not collapsed means the poll is awake and owns this; it reads the cursor
    // against the island's real shape, which inside the panel is most of what
    // this element is not. In the hand, nothing is a hover.
    if (!this.collapsed || this.carry || this.gesture.isActive || this.picker.menuIsUp) return;
    this.hushAfterHop();
    // Just put down under this pointer: shut until it has left once.
    if (!this.hoverGate.hovering(true)) return;
    Sound.resume();
    if (State.mode === "expanded") return;
    // A docked tab is a dock: resting the pointer on it opens nothing, and
    // every slot answers a click instead (`tabClick`). The strip it hides into
    // still wakes to the tab, which then stays up under the pointer; leaving
    // re-arms the fold.
    if (this.anchorGeom.dock) {
      if (State.mode === "hidden") this.fsm.reveal();
      this.fsm.cancelTimers();
      return;
    }
    // At the top the island is in a dead corner of the screen, so a touch of it
    // is a request. At the bottom it lies across the route to the clock and the
    // tray, so down there the pointer has to mean it.
    // Put down out in the open it is neither: a moment, so crossing it is not
    // asking for it.
    const free = this.anchorGeom.hug == null;
    if (this.anchorGeom.edge === "top" && !free) {
      this.fsm.mouseEntered();
      return;
    }
    // Already counting: `mousemove` comes here as well as `mouseenter`, and
    // re-arming on every move would turn "rest the pointer here" into "stop
    // dead here", which is not what the strip has always asked for.
    if (this.wakeDwell != null) return;
    this.openAfter(free ? FREE_HOVER_DELAY_MS : WAKE_DWELL_MS, () => this.collapsed);
  }

  /** Opens once the pointer has stayed `ms`; `clearWakeDwell` is it leaving first. */
  private openAfter(ms: number, still: () => boolean) {
    this.clearWakeDwell();
    this.wakeDwell = window.setTimeout(() => {
      this.wakeDwell = null;
      if (State.settings.enabled
          && !asleepFor(State.settings.standby, State.settings.alwaysVisible)
          && still() && State.mode !== "expanded" && !this.carry && !this.lifting) {
        this.fsm.mouseEntered();
      }
    }, ms);
  }

  /** The window was handed back from a carry a moment ago: `LANDING_SETTLE_MS`. */
  private justLanded(): boolean {
    return performance.now() - this.landedAt < LANDING_SETTLE_MS;
  }

  private clearWakeDwell() {
    if (this.wakeDwell != null) {
      window.clearTimeout(this.wakeDwell);
      this.wakeDwell = null;
    }
  }

  // ── Input ───────────────────────────────────────────────────────────────────

  private wireInput() {
    // Two things can be hit while the window is collapsed, and only ever one of
    // them at a time: the wake strip, where the island has retracted into the
    // screen edge and left six invisible pixels, and the island itself, where
    // it rests as the compact bar and fills the window it is in — covering the
    // strip, so the strip never hears a thing. Same answer from either.
    // `mousemove` beside `mouseenter` because `mouseenter` is an edge, and the
    // window can arrive under a pointer that is already there: switch Coucou
    // off with the pointer in that corner and back on again, or let the panel
    // shrink to the bar under a hand that has not moved. No enter is fired for
    // either, the poll is parked, and `onCursor` stands down while collapsed —
    // so without this there is no way back in at all.
    for (const el of [this.wakeStrip, this.islandEl]) {
      el.addEventListener("mouseenter", () => this.wakeFromDom());
      el.addEventListener("mousemove", () => this.wakeFromDom());
      el.addEventListener("mouseleave", () => {
        this.clearWakeDwell();
        // Left once: a hand that just put the island down may open it again.
        if (this.collapsed && !this.carry && !this.justLanded()) this.hoverGate.hovering(false);
      });
    }

    // The snow parts for the pointer. From the island's own events rather than
    // the cursor poll: the poll is parked while the window is the resting bar,
    // and these fire in every state, through whatever card is on top.
    this.islandEl.addEventListener("mousemove", (e) => {
      const rect = this.islandRect();
      this.snow.setPointer({ x: e.clientX - rect.x, above: rect.y + rect.h - e.clientY });
    });
    this.islandEl.addEventListener("mouseleave", () => this.snow.setPointer(null));

    // A press on the island, or on a docked tab's handle: a click, or a carry.
    this.islandEl.addEventListener("pointerdown", (e) => this.press(e, "island"));
    this.handleEl.addEventListener("pointerdown", (e) => this.press(e, "handle"));
    // A right-click on a docked tab takes the slot under it off: the dock's
    // own way of saying "not this one" (`tabRightClick` on the Mac). Only
    // over a slot — an open card has text fields in it, and a right-click
    // there is somebody reaching for Paste.
    this.islandEl.addEventListener("contextmenu", (e) => {
      if (this.rightClick(e.clientX, e.clientY)) e.preventDefault();
    });
    // On the window, not the island: a carry ends wherever the hand stopped,
    // and by then the pointer is usually nowhere near where it started.
    window.addEventListener("pointermove", (e) => this.pointerMoved(e));
    window.addEventListener("pointerup", (e) => this.pointerReleased(e));
    // A press something else took: a carry still in the hand is put down where
    // the pointer last was, rather than left hanging there.
    window.addEventListener("pointercancel", () => {
      this.pendingClick = false;
      const carrying = this.gesture.isCarrying;
      this.gesture.cancel();
      if (this.lifting) this.lifting.cancelled = true;
      const c = this.carry;
      if (carrying && c) this.release(c.pointer.x, c.pointer.y);
    });

    window.addEventListener("keydown", (e) => {
      if (e.key === "Escape") {
        // A screen first: it holds the island open, so `collapse` would
        // refuse it, and Escape is one of the ways the user takes it away.
        // While the page itself has the keyboard, Rust sends "page-escape".
        if (this.held) this.cancelCarry();
        else if (this.pickerOpen) this.setPickerOpen(false);
        else if (this.viewHoldsIslandOpen) this.closeScreen();
        // The timer's card pins nothing: that is an approval waiting behind it.
        else if (this.showsTimer) this.dismiss();
        else if (State.mode === "expanded" && !State.isPinned) {
          // Out of a card of Jarvis's to its list, and out of that to the four.
          if (State.view !== "jarvis" || !Jarvis.stepBack()) this.collapse();
        }
      }
      State.lastActivity = performance.now();
    });

    void onDragDrop((e) => this.onDragDrop(e));

    // Outside Tauri (plain browser) drive the cursor from DOM events so the
    // island can be inspected with `npm run dev`.
    if (!IS_TAURI) {
      this.followPageCursor();
      for (const [name, down] of [["keydown", true], ["keyup", false]] as const) {
        window.addEventListener(name, (e) => { if (e.key === "Alt") this.carryAlt(down); });
      }
    }
  }

  /**
   * Takes the cursor from the page's own mouse events instead of Rust's poll.
   * Used where the OS has no global cursor position (Wayland): the events only
   * fire while the pointer is over the island, so leaving the window is
   * reported as a cursor far away, which is what the poll would have said.
   */
  followPageCursor() {
    this.pageCursor = true;
    window.addEventListener("mousemove", (e) => this.onCursor(e.clientX, e.clientY));
    window.addEventListener("mouseout", (e) => {
      if (e.relatedTarget == null) this.onCursor(-10_000, -10_000);
    });
  }

  /** Cursor in window-logical coordinates. */
  onCursor(x: number, y: number) {
    // A carried island is under the pointer in every frame. Letting the rest
    // of this run would be the island telling itself it is being hovered all
    // the way across the screen, which is how a carry would end with a card
    // open under the hand that was moving it. On the surface the pointer is
    // only where the island goes: from Rust's poll on Windows, from the page's
    // own events on Linux.
    if (this.carry) {
      if (!this.carry.demo && this.carry.phase === "carrying") this.carryTo(x, y);
      return;
    }
    // Lifting: the pointer may already be on the surface the window is
    // becoming, measured against an island that is not drawn there yet.
    if (this.lifting || this.picker.menuIsUp) return;
    State.mouse = { x, y };
    const rect = this.islandRect();
    State.mouseInIsland = { x: x - rect.x, y: y - rect.y };

    // Windows sends no cursor position with an OLE drag, so the drop sequence is
    // fed from the Win32 cursor poll instead — it runs throughout the drag.
    if (UploadSeq.isActive && !UploadSeq.dropped) {
      UploadSeq.updateCursor(State.mouseInIsland.x, State.mouseInIsland.y);
    }

    // Tested against where the island is *going*, not where the animation has
    // got to: a rect that grows and shrinks past a stationary cursor hands the
    // state machine enter/leave edges that the pointer never produced, and the
    // animation ends up driving the state that drives the animation.
    const hit = this.targetRect();
    const m = State.mode === "expanded" ? STAY_MARGIN : ENTER_MARGIN;
    const inIsland =
      x >= hit.x - m && x <= hit.x + hit.w + m &&
      y >= hit.y - m && y <= hit.y + hit.h + m;

    // Not while the window is collapsed. The resting bar fills its own window,
    // so on Wayland — where this runs off the page's own mousemove — every
    // pointer crossing it reads as a hover and would open the island on
    // contact. `wakeFromDom` owns the enter edge down there, dwell and all,
    // because at a bottom corner the pointer is as often only on its way to the
    // clock. Where the cursor poll exists it is parked by then and none of this
    // runs at all; the guard is what makes the two platforms agree.
    //
    // Just put down, it stays shut under the hand that put it there until
    // that hand has left it once (`HoverGate`).
    // The "+" card is the tab's: on it is on the island.
    const inPicker = this.pointerInPicker(x, y);
    if (inIsland && !this.wasHovering && State.mode !== "expanded" && !this.collapsed) this.hushAfterHop();
    // A button being dragged along the tab keeps the hand on it however far
    // the pointer strays; letting go is what can end the hover.
    const hovering = this.hoverGate.hovering(
      inIsland || inPicker || this.tabDrag != null || (this.hoverGate.quiet && this.justLanded()));
    if (hovering && !this.wasHovering && !this.collapsed) {
      if (this.fsm.state === "coucou") this.greeting.hover();
      // The pointer is here: whatever countdown was running is off, and the
      // island stays open until it leaves.
      this.homeCollapseAt = null;
      if (this.anchorGeom.dock && State.mode !== "expanded") {
        // A docked tab is a dock: resting the pointer on it opens nothing
        // (`tabClick` answers the slots). The strip wakes to the tab, which
        // stays up under the pointer; leaving re-arms the fold.
        if (State.mode === "hidden") this.fsm.reveal();
        this.fsm.cancelTimers();
      } else if (this.anchorGeom.hug == null && State.mode !== "expanded") {
        // Out in the open, crossing it is not asking for it.
        this.openAfter(FREE_HOVER_DELAY_MS, () => this.wasHovering);
      } else if (this.anchorGeom.edge !== "top" && State.mode !== "expanded") {
        // Closed in the window of an open one, for the light of a timer: this
        // edge asks for the same rest as in its own (`wakeFromDom`).
        this.openAfter(WAKE_DWELL_MS, () => this.wasHovering);
      } else {
        this.fsm.mouseEntered();
      }
    }
    if (!hovering && this.wasHovering) {
      this.clearWakeDwell();
      // Leaving no longer starts a countdown worth drawing — the island is on
      // its way out within the grace period.
      this.homeCollapseAt = null;
      this.fsm.mouseLeft();
      // Left the tab and its card both: the card goes, as a menu would. Rust
      // reports no press outside the window, so the leave is what closes it.
      if (this.pickerOpen) this.setPickerOpen(false);
    }
    this.wasHovering = hovering;
    this.wasInIsland = inIsland;

    // Which slot of a resting tab the pointer is on, for its hover.
    const ir = this.islandRect();
    const hoverSlot = this.tabResting() && inIsland && this.tabDrag == null
      ? slotAt({ x: x - ir.x, y: y - ir.y }, this.tabSlotCount())
      : null;
    if (hoverSlot !== this.tabHover) {
      this.tabHover = hoverSlot;
      this.paintTabHover();
    }

    // Bot hover → love
    const overBot = State.mode === "expanded" && State.stateOverride == null && this.isBotHit(x, y);
    if (overBot && !this.botHovering) this.botHoverIn(x, y);
    if (!overBot && this.botHovering) this.cancelBotHover();
    this.botHovering = overBot;
    if (this.botHovering) {
      const d = Math.hypot(x - this.botHoverStart.x, y - this.botHoverStart.y);
      if (d > 40) {
        this.botHoverStart = { x, y };
        this.scheduleLove();
      }
    }

    this.ensureRunning();
  }

  private isBotHit(x: number, y: number): boolean {
    // Nothing to slap or hover where nothing is drawn. The drop keeps its
    // Mochi and so goes on answering here.
    if (this.charactersOff) return false;
    // On a screen Mochi is a face in the header row — the Mac's there takes no
    // clicks — and the site has none at all.
    if (this.viewHoldsIslandOpen) return false;
    const rect = this.islandRect();
    const cx = rect.x + this.botCx.value;
    const cy = rect.y + this.botCy.value;
    const radius = this.botSize.value / 2;
    return (x - cx) ** 2 + (y - cy) ** 2 <= radius * radius;
  }

  private botHoverIn(x: number, y: number) {
    if (performance.now() / 1000 - this.lastLoveTime < 6) return;
    this.botHoverStart = { x, y };
    this.engine.blink();
    this.engine.tgEs = 1.08;
    Sound.play("hover");
    this.scheduleLove();
  }

  private scheduleLove() {
    if (this.botHoverTimer != null) window.clearTimeout(this.botHoverTimer);
    this.botHoverTimer = window.setTimeout(() => {
      this.botHoverTimer = null;
      if (!this.botHovering || State.stateOverride != null) return;
      if (performance.now() / 1000 - this.lastLoveTime < 6) return;
      this.lastLoveTime = performance.now() / 1000;
      this.emote("love");
      Sound.play("love");
    }, 1900);
  }

  private cancelBotHover() {
    if (this.botHoverTimer != null) window.clearTimeout(this.botHoverTimer);
    this.botHoverTimer = null;
    this.engine.tgEs = 1;
  }

  /** Three slaps → dizzy + confused view for 3.3 s, then back. */
  private handleDizzy() {
    this.prevViewBeforeConfused = State.view;
    State.stateOverride = "dizzy";
    this.engine.setState("dizzy");
    Sound.play("dizzy");
    this.alert("confused");
    if (this.confusedRecovery != null) window.clearTimeout(this.confusedRecovery);
    this.confusedRecovery = window.setTimeout(() => {
      this.confusedRecovery = null;
      State.stateOverride = null;
      this.engine.setState(State.displayState);
      if (State.view === "confused") {
        const fallback = State.defaultView();
        this.setView(this.prevViewBeforeConfused === "confused" ? fallback : this.prevViewBeforeConfused);
      }
      this.emote("happy");
    }, 3300);
  }

  // ── Frame loop ──────────────────────────────────────────────────────────────

  ensureRunning() {
    if (this.running) return;
    this.running = true;
    this.lastFrame = performance.now();
    requestAnimationFrame(this.frame);
  }

  private frame = (nowMs: number) => {
    // Never below zero: `lastFrame` starts as performance.now(), and the first
    // frame's timestamp is when that frame began, which can be earlier. In a
    // window the browser is throttling — a frame on a page, a webview the OS
    // has paused — it is earlier by far, and a spring stepped backwards in time
    // does not settle: it flings the island thousands of pixels wide.
    const dt = Math.max(0, Math.min(0.05, (nowMs - this.lastFrame) / 1000));
    this.lastFrame = nowMs;

    // A view written straight into `State.view`, round `setView`: caught before
    // this frame moves anything, so a page still goes before its card does and
    // a hold the old screen took is let go. Nothing in the app does this any
    // more; this is so the next one cannot leave a page or a hold behind.
    if (this.screenView !== State.view) this.screenChanged();

    this.width.step(dt, nowMs);
    this.height.step(dt, nowMs);
    this.radius.step(dt, nowMs);
    this.shoulder.step(dt, nowMs);
    this.lifted.step(dt, nowMs);
    this.ringOpen.step(dt, nowMs);
    // In the hand the island goes where the pointer puts it; landing, it
    // springs from where it was let go into its spot.
    const carry = this.carry;
    if (carry && !carry.parked) {
      this.carryX.step(dt);
      this.carryY.step(dt);
      this.carryFrame(carry, nowMs);
    }
    this.applyGeometry();
    if (carry) {
      this.drawTwin(carry, nowMs);
      this.drawMark();
    }
    if (carry?.phase === "landing" && !carry.homeward && this.carryX.settled && this.carryY.settled
        && !this.width.animating && !this.height.animating && nowMs >= this.kickUntil && !this.crossing) {
      this.settleCarry();
    }

    if (this.tabLeavingUntil > 0 && nowMs >= this.tabLeavingUntil) {
      this.tabLeavingUntil = 0;
      this.dirty = true;
    }
    if (this.dirty) {
      this.dirty = false;
      this.syncDom();
    }

    this.updateBotTargets();
    this.botCx.step(dt);
    this.botCy.step(dt);
    this.botSize.step(dt);

    const greetingActive = State.mode === "expanded" && State.view === "greeting";
    if (greetingActive) {
      const gctx = this.greetingCanvas.getContext("2d");
      if (gctx) {
        const dpr = Math.min(2, window.devicePixelRatio || 1);
        gctx.setTransform(dpr, 0, 0, dpr, 0, 0);
        this.greeting.draw(gctx);
      }
    } else if (!this.charactersOff) {
      // Kept running even while the drop canvas is up, so the island's own Mochi
      // is already in the right place the moment the canvas fades out. Not kept
      // running behind an opacity of zero, though: a canvas nobody can see must
      // not cost a frame every 16 ms.
      this.drawBot(dt);
    }
    // ChatGPT's own Mochi, in his row: drawn while the view is up and through
    // the 0.16 s it takes to fade out, and the rest of the time run on out of
    // sight for as long as he exists — the Mac's TimelineView runs his
    // unless the island is hidden. An emote or a spark that started on another
    // card plays out there and then, rather than waiting for the row to come
    // up and going off on it all at once.
    const row = this.liveRow();
    const rowUp = row != null && this.rowMochiOn;
    if (this.rowWasUp && !rowUp) this.rowLeftAt = nowMs;
    this.rowWasUp = rowUp;
    // A fold takes him too, but his view still fades: he goes on moving in it.
    const rowFading = !rowUp && !State.settings.hideCharacters
      && nowMs - this.rowLeftAt < VIEW_FADE_OUT_MS;
    if (rowUp || rowFading) this.drawRowBot(dt);
    else if (row) this.stepRowBot(dt);

    const uploadActive = this.uploadActive;
    if (uploadActive) this.uploadCanvas.draw(UploadSeq.frame(), nowMs / 1000);
    this.uploadCanvas.el.classList.toggle("on", uploadActive);
    this.viewsEl.classList.toggle("hidden-by-upload", uploadActive);

    tickMiniBots(dt);
    tickJarvis(dt, State.mouse);
    this.views.get(State.view)?.tick?.(nowMs);
    if (UploadSeq.isActive) this.stepSequence();
    this.updateCountdown(nowMs);

    // Nothing is drawn while the island is hidden, so nothing may keep the loop
    // alive either. This used to read `... || this.engine.busy || State.mode !==
    // "hidden"`, and engine.busy is permanently true for any state with a
    // looping animation — breathing, ratelimit sweat, sleeping z's, the search
    // sweep — so a hidden island went on burning frames in exactly the states it
    // spends most of its life in. Geometry still has to finish retracting.
    //
    // `drawMode`, so hidden means nothing on screen rather than nothing open.
    // One rule, deliberately: if Mochi is on screen, Mochi is alive. A still
    // character in the corner is what this app looks like when it has died, and
    // freezing one would need a wake-up for every state change, the countdown
    // and the mini bots included — more ways to leave a stuck frame than a
    // 20 px canvas is worth. What a resting island was costing is the native
    // cursor poll and a transparent 760x620 always-on-top window, and both are
    // gone by the time this runs.
    //
    // That rule also covers the island dropped out in the open with the
    // preference off, which rests as the bar because there is no edge to
    // retract into. That one used to stop dead — because it was drawing an
    // empty bar, which is the bug above. A visible Mochi has to be drawn, so
    // showing it and parking the loop are not both available.
    const settling =
      this.width.animating || this.height.animating || this.radius.animating
      || this.shoulder.animating || this.lifted.animating || this.ringOpen.animating
      || this.cardFold != null || this.tabLeavingUntil > 0;
    // A page goes over its card once the island is still — and is moved, or
    // taken off, if the island goes anywhere while it is up.
    this.pages.frame(this.islandRect(), settling);
    const busy = this.carry != null || (this.drawMode() === "hidden"
      ? settling
      : settling ||
        !this.botCx.settled || !this.botCy.settled || !this.botSize.settled ||
        greetingActive || this.engine.busy || UploadSeq.isActive || this.pages.pending ||
        (this.showsYear && NewYear.isMoving) ||
        rowFading || (row != null && row.busy) || jarvisMoves());

    if (busy) {
      requestAnimationFrame(this.frame);
    } else {
      this.running = false;
      Sound.idle();
    }
  };

  private updateBotTargets() {
    // `drawMode`, not `State.mode`: a resting island is hidden as far as the
    // machine is concerned and a compact bar as far as the screen is, and this
    // is the screen's question. Asked the machine, it answers opacity 0 — which
    // is an empty black bar in the corner, Mochi and all left out of it.
    const p = botPosition(this.drawMode(), State.view, this.height.value, State.uploadProgress,
                          State.settings.homeContent, State.homeShowsPlayer, this.form(),
                          this.tabMochiSlot());
    this.botCx.target = p.cx;
    this.botCy.target = p.cy;
    this.botSize.target = p.diameter / 0.6;
    // On a docked tab he goes with the card on its spring, out and back,
    // rather than bouncing in on his own after it.
    const onTab = this.anchorGeom.dock != null && !this.held;
    for (const spring of [this.botCx, this.botCy, this.botSize]) {
      if (onTab) spring.configure(TAB_CLOSE_RESPONSE, TAB_CLOSE_DAMPING);
      else spring.configure(0.5, 0.72);
    }
    // Dragged down a docked tab he rides under the pointer, like any other
    // button in hand, and without his spring: at half a second it would
    // leave him a column behind the hand.
    const dragY = this.tabMochiDragY();
    if (dragY != null) this.botCy.set(dragY);

    const greetingActive = State.mode === "expanded" && State.view === "greeting";
    // The site draws over the whole island, and on the Mac it covers him as he
    // goes. ChatGPT does not: there he stays in sight while he shrinks away on
    // his springs, and the row's own Mochi arrives with the view.
    const screen = State.mode === "expanded" && isScreen(State.view);
    const covered = State.mode === "expanded" && State.view === "web";
    // Under a pixel there is nothing of him left to draw. The size spring goes
    // through zero on its way down, and a canvas kept at its 1 px floor would
    // still put a speck where he was heading.
    const gone = this.botSize.value < 1;
    // The drop canvas draws its own Mochi; two of them would overlap.
    // A character chosen for the tab draws in Mochi's slot; Mochi steps aside.
    const visible = p.opacity > 0 && !greetingActive && !this.uploadActive && !this.charactersOff
      && !covered && !gone && !this.tabWearsOther();
    // The year's card has a Mochi of its own in a hat: he gives up his place to
    // that one as it opens, and is back in it once it has gone.
    const fold = this.cardFold;
    const goes = fold?.gone != null ? fold.until - TAB_MORPH_MS + YEAR_FADE_OUT_MS : null;
    const seen = goes != null ? clamp((performance.now() - goes + 100) / 200, 0, 1)
      : State.view === "newYear" && State.mode === "expanded" ? clamp(1 - NewYear.age / 0.15, 0, 1) : 1;
    this.botCanvas.style.opacity = visible ? String(seen) : "0";

    // No glow on a screen: the island's Mochi has stepped out of both, his glow
    // going with his diameter as the Mac's does, and the row's is drawn
    // without one.
    if (State.mode === "expanded" && State.view !== "uploading" && !greetingActive
        && !this.uploadActive && !this.charactersOff && !screen) {
      const d = p.diameter;
      const color = botGlowColor(State.displayState);
      this.botGlow.style.display = "block";
      this.botGlow.style.width = `${d * 2.2}px`;
      this.botGlow.style.height = `${d * 2.2}px`;
      this.botGlow.style.left = `${this.botCx.value - d * 1.1}px`;
      this.botGlow.style.top = `${this.botCy.value - d * 1.1}px`;
      this.botGlow.style.background = `radial-gradient(circle, ${color} 0%, transparent 62%)`;
      this.botGlow.style.opacity = String(botGlowOpacity(State.displayState));
    } else {
      this.botGlow.style.display = "none";
    }
  }

  private drawBot(dt: number) {
    const size = this.botSize.value;
    const w = Math.max(1, Math.round(size));
    const hCss = w + BOT_OVERHANG;
    const dpr = Math.min(2, window.devicePixelRatio || 1);
    if (this.canvasPx !== w) {
      this.canvasPx = w;
      this.botCanvas.width = Math.round(w * dpr);
      this.botCanvas.height = Math.round(hCss * dpr);
      this.botCanvas.style.width = `${w}px`;
      this.botCanvas.style.height = `${hCss}px`;
    }
    this.botCanvas.style.left = `${this.botCx.value - w / 2}px`;
    this.botCanvas.style.top = `${this.botCy.value - BOT_OVERHANG / 2 - hCss / 2}px`;

    const ctx = this.botCanvas.getContext("2d");
    if (!ctx) return;
    this.paintMochi(this.engine, this.ato, ctx, dpr, w, hCss, BOT_OVERHANG, dt);
  }

  /**
   * Whether ChatGPT's row has its Mochi to draw: the view up, the characters
   * on. The Mac's row leaves its `BotCanvasView` out with them off.
   */
  private get rowMochiOn(): boolean {
    return State.mode === "expanded" && State.view === "webchat" && !State.settings.hideCharacters;
  }

  /**
   * Whether ChatGPT's row has a Mochi at all, on screen or not. The Mac builds
   * every view's content at once, the row's `BotCanvasView` among them, inside
   * `IslandContentView` — which is there while the island is open on its cards
   * and nowhere else: the greeting and the drop canvas take its place, a fold
   * takes it away. With the characters off the row leaves him out.
   */
  private get rowExists(): boolean {
    return State.mode === "expanded" && State.view !== "greeting" && !this.uploadActive
      && !State.settings.hideCharacters;
  }

  /**
   * The row's Mochi, or null while there is none — and a new one the first
   * time he is asked for after there was none, as SwiftUI builds the view
   * again: a fresh engine and orb, put in the island's state at once
   * (`.onAppear { setState(force: true) }`). Nothing is said to him while he
   * does not exist, and nothing said to an earlier one is kept, so there is no
   * store of hearts and sparks to go off on him when ChatGPT next opens.
   */
  private liveRow(): BotEngine | null {
    const exists = this.rowExists;
    if (exists && !this.rowLive) {
      this.rowEngine = new BotEngine();
      this.rowAto = new AtoDriver(true);
      this.rowEngine.setState(State.displayState, true);
    }
    this.rowLive = exists;
    return exists ? this.rowEngine : null;
  }

  /**
   * ChatGPT's row Mochi — `BotCanvasView(state:)` in `.frame(width: 34,
   * height: 34)`, no room kept for hearts — into the canvas the row holds for
   * him. Everything else is the island's Mochi's: the same owner, character,
   * colour, state and gaze, drawn by the same code.
   */
  private drawRowBot(dt: number) {
    if (!this.rowCanvas?.isConnected) {
      this.rowCanvas = this.views.get("webchat")?.el.querySelector<HTMLCanvasElement>(".wc-mochi canvas") ?? null;
    }
    const canvas = this.rowCanvas;
    if (!canvas) return;
    const side = ROW_MOCHI;
    const dpr = Math.min(2, window.devicePixelRatio || 1);
    const px = Math.round(side * dpr);
    if (canvas.width !== px || canvas.height !== px) {
      canvas.width = px;
      canvas.height = px;
    }
    const ctx = canvas.getContext("2d");
    if (!ctx) return;
    this.paintMochi(this.rowEngine, this.rowAto, ctx, dpr, side, side, 0, dt);
  }

  /** The row's Mochi with his view off screen: run on, as `drawRowBot` would, and not drawn. */
  private stepRowBot(dt: number) {
    this.paintMochi(this.rowEngine, this.rowAto, null, 1, ROW_MOCHI, ROW_MOCHI, 0, dt);
  }

  /**
   * One Mochi, dressed and drawn: what BotCanvasView pushes into its engine
   * every frame, for whichever canvas is asking — the island's own, or the one
   * in ChatGPT's row. `w` × `h` is the canvas in CSS px, `overhang` the room
   * it keeps above him for hearts. No `ctx`: dressed and run, but not drawn.
   */
  private paintMochi(
    engine: BotEngine, ato: AtoDriver, ctx: CanvasRenderingContext2D | null,
    dpr: number, w: number, h: number, overhang: number, dt: number,
  ) {
    // The owner of the *view*, not whoever holds focus — `characterOwnerId`.
    // An Ato card is Ato's whichever pill was clicked last, as on the Mac.
    const owner = State.characterOwnerId;
    // Faded while that pill's service cannot be reached.
    const ownerColor = State.displayOwnerColor;
    engine.bodyColor = ownerColor ? hexToRGB(ownerColor) : null;
    // Pushed every frame, like bodyColor above: the user can change characters
    // in Settings while the island is open, and a value read once would go stale.
    engine.character = State.characterFor(owner);
    engine.particleOverhang = overhang;
    // Where the island's Mochi is, as BotCanvasView reads it off `botPosition`
    // for every canvas — the row's included, which on the Mac looks from the
    // view's (0, 0) too.
    engine.lookX = this.lookX();
    engine.lookY = this.lookY();
    // A glass on the two hydration cards and nowhere else: every other view
    // draws him exactly as before. Pushed every frame, like the rest.
    const glass = this.glass;
    engine.waterLevel = glass ? Hydration.level : null;
    engine.waterColor = Hydration.paused ? WATER_PAUSED : WATER_COLOR;
    if (engine.morph > 0.3) {
      engine.slotHTarget = State.fileDragOver ? 0.2 : 0;
    } else {
      engine.slotHTarget = 0;
      if (engine.morph < 0.05) {
        engine.slotH = 0;
        engine.slotHVel = 0;
      }
    }
    engine.setDancing(this.dancing);
    engine.update(dt);
    // Ato wears its own mascot. Not mid-gulp: the mailbox a file drops into
    // is Mochi's, whoever is in focus.
    // Nor on the hydration cards: the glass that fills is Mochi, and an orb
    // has no body to fill.
    if (owner === ATO_PILL && engine.morph < 0.05 && !glass) {
      // Ato's own state, as on the Mac: the pill's, unless something overrides
      // the island (a dizzy spell), whatever else holds focus.
      const pill = State.tasks.find((t) => t.id === ATO_PILL)?.state ?? "idle";
      const asked = atoStateFor(State.stateOverride ?? pill, State.messageStatus.ato?.state, State.wornPresence);
      // Reacting as Mochi would: the engine above has run every hover, slap and emote.
      const nowS = performance.now() / 1000;
      // Asked even when nothing is drawn: the orb keeps its own clock, and one
      // run out of sight is in step when its view comes up.
      const frame = ato.frame(nowS, asked, reactionFrom(engine));
      if (!ctx) return;
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      ctx.clearRect(0, 0, w, h);
      engine.applyDance(ctx, w, h);
      // `engine.character` is Ato's here — set from the same owner above.
      drawAtoInBotFrame(ctx, frame, w, h, overhang, atoFestiveFrom(engine, nowS));
      engine.drawParticlesOnly(ctx, w, h);
      return;
    }
    if (!ctx) return;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, w, h);
    engine.applyDance(ctx, w, h);
    engine.draw(ctx, w, h);
  }

  /** Mochi is made of glass: the island is showing the water. */
  private get glass(): boolean {
    return State.mode === "expanded" && WATER_VIEWS.has(State.view) && Hydration.enabled;
  }

  /**
   * Dancing to music, on the same conditions as BotCanvasView: something
   * playing, the Now Playing pill on, a calm state, and the island either
   * folded or showing the player. And to the timer's alarm, for as long as it
   * rings. The resting copies dance by it too.
   */
  private get dancing(): boolean {
    if (this.alarmRings) return !reducedMotion();
    const calm: BotStateName[] = ["idle", "working", "thinking", "searching", "finished"];
    return State.media.isPlaying
      && State.settings.activeIntegrations.includes("integration_music")
      && calm.includes(State.displayState)
      && (State.mode === "compact"
        || (State.mode === "expanded" && State.view === "overview" && State.focusId === "integration_music"));
  }

  /**
   * An emote, for every Mochi the island has. The Mac posts `.triggerEmote`
   * and each `BotCanvasView` there is takes it — ChatGPT's row's as much as
   * the island's — so a glass logged while ChatGPT is up still makes him
   * happy. The row's only while it has a Mochi: with the island folded there
   * is no view to hear it.
   */
  private emote(name: BotEmoteName, duration?: number) {
    this.engine.triggerEmote(name, duration);
    this.liveRow()?.triggerEmote(name, duration);
  }

  /** BotCanvasView.lookX / lookY — tanh of the distance to the bot. */
  private lookX(): number {
    const rect = this.islandRect();
    const botScreenX = rect.x + this.botCx.value;
    return Math.tanh((State.mouse.x - botScreenX) / 260);
  }

  /**
   * From where he is, not from the top of the window: the island sits at the
   * bottom of the screen, against a side or anywhere it was put — the Mac's
   * `islandScreenMinY + botCy`.
   */
  private lookY(): number {
    const rect = this.islandRect();
    return -Math.tanh((State.mouse.y - (rect.y + this.botCy.value)) / 200);
  }

  /** The hairline that drains while a notification is holding itself open. */
  private updateCountdown(nowMs: number) {
    const px = this.countdownWidth(nowMs);
    this.countdown.style.width = `${px}px`;
    // The snow lies on the same edge, and a white hairline on white snow is no
    // hairline: it steps aside for as long as this is showing.
    this.snow.setCounting(px > 0);
  }

  private countdownWidth(nowMs: number): number {
    // Drawn for a pinned alert too: it is counting down like everything else.
    if (State.mode !== "expanded" || this.fsm.heldOpen || this.homeCollapseAt == null) {
      return 0;
    }
    const total = this.fsm.holdDurationMs / 1000;
    const windowS = Math.min(10, total * 0.6);
    const remaining = (this.homeCollapseAt - nowMs) / 1000;
    if (remaining <= 0) {
      this.homeCollapseAt = null;
      return 0;
    }
    return remaining < windowS ? Math.max(0, clamp(remaining / windowS, 0, 1) * 160) : 0;
  }

  /**
   * Whether there is snow, and whether the island is open under it.
   *
   * The season is asked again on every change rather than once at boot: an
   * island left running over the sixth of January should not still be snowed
   * on in February.
   */
  private syncSnow() {
    this.snow.setEnabled(State.settings.islandSnow
      && (import.meta.env.DEV || isFestiveSeason()));
    this.snow.setExpanded(State.mode === "expanded");
    this.snow.setVisible(State.mode !== "hidden");
    // A resting docked tab's snow is at its foot; anything else has a floor.
    const dock = this.anchorGeom.dock;
    this.snow.setFoot(dock && this.tabResting()
      ? { slots: this.tabSlotCount(), mirrored: dock.side === "right" } : null);
  }

  /** The light of a sent message, on whatever is showing it. */
  private syncGlow() {
    const lit = SendGlow.notice != null;
    // The cards let it through, and their rows are read on the colour.
    this.islandEl.classList.toggle("glow-lit", lit);
    this.islandEl.classList.toggle("glow-covered", lit && !SendGlow.fading);
    this.glow.show(SendGlow.glow);
    const holds = SendGlow.holdsCard() || SendGlow.holdsHome();
    // It was all that held the card, and the pointer is already gone: nothing
    // else would start the timer that folds it.
    if (this.glowHeld && !holds && State.mode === "expanded" && !this.wasInIsland) this.fsm.mouseLeft();
    this.glowHeld = holds;
  }

  /** Whether a message being sent was holding the island at the last sync. */
  private glowHeld = false;

  // ── DOM sync ────────────────────────────────────────────────────────────────

  private syncDom() {
    const expanded = State.mode === "expanded";
    const greetingActive = expanded && State.view === "greeting";

    // A file staged or taken off, a recording started or over: none of them is
    // a field gaining or losing the caret, which was all that used to say so.
    this.fsm.heldOpen = this.holdsOpen();
    this.syncGlow();

    const contentShown = expanded && !greetingActive;
    // On its way open or shut, `placeCard` has the opacity.
    if (!this.cardFold) this.contentEl.style.opacity = contentShown ? "1" : "0";
    this.contentEl.style.pointerEvents = contentShown ? "auto" : "none";
    // Out of sight, its looping animations stop (style.css, `#content.resting`).
    this.contentEl.classList.toggle("resting", !contentShown && !this.cardFold);
    this.greetingCanvas.style.display = greetingActive ? "block" : "none";

    // Not by the mode: folding, it would put the tabs back over the year.
    this.contentEl.classList.toggle("bare", State.view === "newYear");
    NewYear.check();
    this.header.sync();
    // The ten again, wherever they are seen next.
    if (this.lastSyncedView != null && this.lastSyncedView !== State.view) State.replyEmojisOpen = false;
    for (const [name, view] of this.views) {
      const on = name === State.view;
      view.el.classList.toggle("on", on);
      if (on) view.sync();
    }
    // What is on a card can ask for more room while it stays up: the emoji
    // opened, a file staged, a draft on its third line. Nothing navigated, so
    // nothing else has sent the island to its new height.
    if (expanded && !this.away && this.targetSize().h !== this.aimedH) this.animateGeometry(false);

    // The chat is opened by clicking the chat tab, so taking the keyboard when
    // it appears is answering a request. Nothing else may.
    //
    // This used to fire for every view with a field, which included the message
    // card — and that card appears because somebody else sent you something.
    // The island took the keyboard mid-sentence and the next keystrokes went to
    // it instead of to whatever was being typed in. That is the freeze: not the
    // machine stalling, the keys going elsewhere.
    if (this.lastSyncedView !== State.view) {
      const left = this.lastSyncedView;
      const wasField = left != null && FIELD_VIEWS.has(left);
      this.lastSyncedView = State.view;
      if (left != null) this.dropCaret(left);
      // "New message" or the direct card was left: nothing of it waits for
      // the next card — not a search under way, not a file staged for
      // somebody, not a clip being recorded for them.
      if (left === "compose" || left === "direct") {
        Composer.cancel();
        ReplyAttachments.clear();
        // Nor its words holding the card that took its place. The list's pick
        // moves on to the direct card, which says what is on it as it opens.
        if (!State.isComposing) this.noteDraft("");
      }
      if (left === "direct") {
        VoiceNote.cancel();
        Composer.draftOverflow = 0;
      }
      if (ASKED_FOR_VIEWS.has(State.view)) {
        const asked = State.view;
        void Bridge.focusWindow(true);
        // Only if it is still what is on screen: a card that took its place
        // in the meantime has already dropped the caret (`dropCaret`), and
        // this would put it back in a field nobody can see.
        window.setTimeout(() => {
          if (State.mode === "expanded" && State.view === asked) this.views.get(asked)?.focus?.();
        }, 120);
      } else if (wasField && !this.viewKeepsKeyboard) {
        // A card. Not for a screen: its page takes the keyboard once it is
        // placed, and closing the screen or folding the island hands it back
        // (`viewKeepsKeyboard`).
        void Bridge.focusWindow(false);
      }
    }

    // Compact mini grid — and the countdown, which takes its slot.
    //
    // Both sides of the compact bar are spoken for: Mochi on the left, this on
    // the right. A running timer is the more urgent of the two.
    const counting = FocusTimer.isEngaged;
    // Four little faces and nothing else, so with the characters off this side
    // of the bar simply goes quiet. Mochi keeps the left.
    // `drawMode` for the same reason Mochi uses it: a bar resting out in the
    // open is drawn as a compact bar and has the same two sides to fill.
    const compact = this.drawMode() === "compact";
    // A reminder nobody has answered puts a little glass in that slot. The
    // clock keeps it — a running timer is still the more urgent — and the
    // faces give it up until the reminder is answered.
    // Docked, the bar stands up as a tab with a column of slots under Mochi,
    // and nothing of the bar's right-hand side applies. The clock and the
    // glass are the cue slot's own there, so once the cue has been
    // right-clicked off the tab neither is drawn at all — without this they
    // were placed at the bar's content centre instead, which on a tab is a
    // glass adrift under the "+" (`compactContent` says the same for the
    // resting copies).
    const tab = compact && this.anchorGeom.dock != null && !this.held;
    const cued = !tab || hasCue(this.tabSlots());
    const sipping = compact && cued && !counting && Hydration.enabled && Hydration.awaiting;
    this.compactSip.sync(sipping);
    const showGrid = compact && !tab && !counting && !sipping && !State.settings.hideCharacters;
    this.compactTimer.sync(compact && cued && counting, tab);
    // The faces too wait for the year's card to be out of their way.
    this.miniGrid.style.transitionDelay = this.cardFold?.gone != null ? `${YEAR_FADE_OUT_MS - 50}ms` : "";
    this.miniGrid.style.opacity = showGrid ? "1" : "0";
    if (showGrid) {
      const others = State.otherTasks.slice(0, 4);
      const key = others.map((t) => t.id).join("|");
      if (this.miniGrid.dataset.key !== key) {
        this.miniGrid.dataset.key = key;
        this.miniGrid.replaceChildren();
        for (const t of others) {
          this.miniGrid.append(createMiniBot(t, 13));
        }
        pruneMiniBots();
      }
    }

    // The docked tab's column, and the window it needs: Rust sizes the dock
    // windows from the slot count, and is told again when it changes —
    // something pinned, a cue come or gone. Not while a card is open, which
    // the fold brings back in step.
    // One under an opening card is faded out first (`fadeOutTabSlots`).
    if (tab || this.tabLeavingUntil === 0) {
      this.syncTabSlots(tab ? this.tabSlots() : []);
      if (!tab) {
        this.tabSlotsEl.style.transition = "none";
        this.tabSlotsEl.style.opacity = "1";
      }
    }
    this.syncSnow();
    const slots = this.tabSlotCount();
    if (slots !== this.lastTabSlots) {
      this.lastTabSlots = slots;
      if (this.anchorGeom.dock && !this.carry && !this.lifting) {
        if (State.mode !== "expanded") void Bridge.setCollapsed(this.collapsed, slots);
        this.animateGeometry(false);
        this.positionWakeStrip();
      }
    }
    if (this.pickerOpen && !tab) this.setPickerOpen(false);
    if (this.tabPress && !tab) this.cancelTabDrag();

    syncMiniBotStates(State.tasks);
    // What is drawn, not the pill's own state: asleep when the pill he is
    // wearing is not in use (`State.displayState`).
    this.engine.setState(this.mochiState);
    // The row's Mochi follows the same state for as long as he exists, as the
    // Mac's `BotCanvasView` does from the moment the island builds its views —
    // a "finished" while folded is no spark kept for later.
    this.liveRow()?.setState(this.mochiState);
    this.publishResting();
  }

  /** What Mochi is, and pleased about it when the timer has run out. */
  private get mochiState(): BotStateName {
    return this.alarmRings ? "finished" : State.displayState;
  }

  /**
   * The island as its resting copies on the other displays draw it — what the
   * Mac's copies read off the shared `AppState` — sent whenever any of it
   * changes, and only in the two modes that have copies (src/replica/).
   */
  private publishResting() {
    const displays = State.settings.displayMode;
    if (displays !== "all" && displays !== "custom" && !this.carry?.twin.isSplit) {
      this.restingSent = "";
      return;
    }
    const resting = this.resting();
    const sent = JSON.stringify(resting);
    if (sent === this.restingSent) return;
    this.restingSent = sent;
    void Bridge.restingState(resting);
    this.twinLayer.setResting(resting);
  }

  private resting(): RestingState {
    const owner = State.characterOwnerId;
    const ato = State.tasks.find((t) => t.id === ATO_PILL)?.state ?? "idle";
    return {
      mode: State.mode,
      botState: this.mochiState,
      owner,
      ownerColor: State.displayOwnerColor,
      dancing: this.dancing,
      ato: owner === ATO_PILL
        ? atoStateFor(State.stateOverride ?? ato, State.messageStatus.ato?.state, State.wornPresence) : null,
      water: this.glass ? { level: Hydration.level, paused: Hydration.paused } : null,
      // The moment it ends rather than what is left, so nothing changes from
      // one second to the next while it runs.
      timer: FocusTimer.isEngaged
        ? {
          kind: FocusTimer.kind,
          total: FocusTimer.total,
          ringing: FocusTimer.isRinging,
          paused: FocusTimer.isPaused,
          endsAt: FocusTimer.endsAtEpoch,
          remaining: FocusTimer.isPaused ? FocusTimer.remaining : 0,
        }
        : null,
      sip: Hydration.enabled && Hydration.awaiting ? Hydration.level : null,
      others: State.otherTasks.slice(0, 4).map((t) => ({
        id: t.id, color: t.color, state: t.state, emote: t.emote ?? null, miniEye: t.miniEye ?? null,
      })),
      atoConnection: State.messageStatus.ato?.state ?? null,
      presence: { ...State.pillPresence },
      tabSlots: this.anchorGeom.dock ? this.restingTabSlots() : [],
      tabWearer: State.settings.tabCharacter === "automatic" ? null : State.settings.tabCharacter,
      tabMascots: State.settings.tabMascots ?? [],
      tabWater: Hydration.level,
      tabJarvis: Jarvis.waiting,
      glow: SendGlow.glow,
    };
  }

  /** What the copies were last sent, so they hear of a change only. */
  private restingSent = "";

  /**
   * A resting copy on another display was clicked: the island comes over and
   * opens there — the Mac's `summonIsland(to:)`. A screen is put away and a
   * card folds, as there; a card being written in stays where it is, and so
   * does the island. Nothing comes out of the hand.
   */
  /**
   * Something the app ring chose that is the island's to run
   * (app_ring/controller.rs): one of the Notchy slot's actions, one of a
   * mascot's buttons, a mascot's own card — `RadialAction.perform` and
   * `AppRingMascotFans.perform` on the Mac. The ring has played its own blip.
   */
  ringDo(what: RingDo) {
    if (!State.settings.enabled) return;
    if ("settings" in what) {
      void Bridge.openSettingsWindow(what.settings);
      return;
    }
    if ("card" in what) {
      this.openCardFromRing(what.card);
      return;
    }
    if ("action" in what) {
      switch (what.action) {
        case "openIsland": this.openFromTab("overview"); return;
        case "clipboard": void Bridge.openClipboardMemory(); return;
        case "timer":
          if (FocusTimer.isEngaged) FocusTimer.stop();
          else {
            this.openFromTab(null);
            this.setView("timer");
          }
          return;
        case "muteSounds":
          this.toggleSound();
          return;
        case "settings": void Bridge.openSettingsWindow("island"); return;
        case "playPause": mediaCommand("playpause"); return;
        case "nextTrack": mediaCommand("next"); return;
        case "previousTrack": mediaCommand("previous"); return;
        default: return;
      }
    }
    switch (what.mascot) {
      // Through the card's own controls, so Notchy's Christmas music answers
      // when that is what is playing.
      case "previousTrack": mediaCommand("previous"); return;
      case "playPause": mediaCommand("playpause"); return;
      case "nextTrack": mediaCommand("next"); return;
      case "seekBack": NowPlayingControls.skip(false); return;
      case "seekForward": NowPlayingControls.skip(true); return;
      case "openInbox": this.openCardFromRing(what.pill); return;
      case "reconnect":
        if (what.pill === "integration_mattermost") void Bridge.mattermostSignIn().catch(() => {});
        else if (what.pill === "integration_ato") void Bridge.atoSignIn().catch(() => {});
        else if (what.pill === "integration_whatsapp") void Bridge.whatsappShowLogin().catch(() => {});
        return;
      case "showQR": void Bridge.whatsappShowLogin().catch(() => {}); return;
      case "markAllRead":
        for (const m of [...State.unreadMessages]) State.dismissMessage(m.id);
        return;
      // "New message…" opens the card on the list of people; a face opens it
      // already addressed to them.
      case "newMessage":
      case "person": {
        const source = sourceForPill(what.pill);
        if (!source) return;
        const person = what.mascot === "person"
          ? Composer.cachedRecents(source).find((p) => p.id === what.person) ?? null
          : null;
        // A face the ring showed and the island no longer knows: the list,
        // rather than a card addressed to nobody. Somebody on Mattermost's or
        // Ato's fan is written to on the direct card, the incoming message's
        // own shape; WhatsApp's people on the list's card.
        Composer.begin(source, person);
        State.setFocus(what.pill);
        this.openFromTab(person && writesOnCard(source) ? "direct" : "compose");
        return;
      }
      default: return;
    }
  }

  /**
   * A pill's own card, asked for from the ring: what a click on its mascot in
   * the side tab does. The ring is not the island's edge, so this is never
   * the first half of "click again for the service behind it".
   */
  private openCardFromRing(pill: string) {
    this.openFromTab(null);
    this.openPill(pill);
    this.lastPillClick = null;
  }

  summon(key: string) {
    if (!State.settings.enabled || this.carry || this.lifting) return;
    if (this.viewHoldsIslandOpen) this.closeScreen();
    if (State.mode === "expanded" && !this.holdsOpen()) this.collapse();
    if (State.mode === "expanded") return;
    void Bridge.moveIslandTo(key).then((screen) => {
      if (!screen || this.carry || this.lifting) return;
      this.setScreen(screen);
      // From folded away too, as the Mac's click opens it: a copy dropped out
      // in the open, or a docked one's strip, can be clicked then.
      if (this.fsm.state === "hidden") this.reveal({ silent: true });
      this.fsm.click();
    });
  }

  /**
   * Builds every view again, in whatever language is now in force.
   *
   * A view holds the words it was built with, so there is no retranslating a
   * card in place: the cheapest correct answer is to make them again. Only the
   * language row calls this, so the cost never shows.
   */
  rebuildViews() {
    this.header = buildHeader(this.viewActions);
    this.views = buildViews(this.viewActions, () => this.animateGeometry(false));
    clear(this.viewsEl);
    for (const v of this.views.values()) this.viewsEl.append(v.el);
    clear(this.contentEl);
    this.contentEl.append(this.header.el, this.viewsEl);
    this.syncDom();
  }

  /** Applies settings coming from Rust, at boot and on every change. */
  applySettings() {
    // Switched back on, Rust puts the window back to the full panel whatever
    // the island was resting in when it went off (`apply_enabled`), and the
    // page is never told the island went away at all. Match it: left thinking
    // the window is still the bar, the island would be drawn at that bar's
    // origin inside a window the size of the screen — Mochi in the middle of
    // the display — until the collapse below caught up.
    if (State.settings.enabled && !this.wasEnabled) {
      this.collapsed = false;
      this.windowFold = "panel";
    }
    this.wasEnabled = State.settings.enabled;
    // One line covers all 28 sounds, at every call site.
    Sound.setEnabled(State.settings.soundEnabled && State.settings.enabled);
    Sound.setVolume(State.settings.soundVolume);
    AlarmPlayer.setVolume(State.settings.alarmVolume);
    if (!(State.settings.soundEnabled && State.settings.enabled)) FocusTimer.mute();
    this.fsm.notificationHoldDelay = State.settings.autoCloseInterval;
    // The fold-away delay, which was a minute written into the machine and a
    // preference nobody read. Moot while `alwaysVisible` is on — the timer it
    // feeds is the one that flag switches off — but it has to be right for the
    // moment the flag goes off, which is the line below.
    this.fsm.petitToHiddenDelay = State.settings.absenceInterval;
    // A setter, and it settles the island that is already on screen: turning
    // this on while Mochi has folded away brings it straight back, turning it
    // off starts the fold it had been holding off.
    this.fsm.alwaysVisible = State.settings.alwaysVisible;
    // The window the island lives in follows the same preference: on, it
    // shrinks to the bar once Mochi has settled into its corner; off, it grows
    // back to the panel and waits out the minute before folding. The setter
    // above only moves the machine, and the machine may already be where it
    // needs to be — turned off while resting, nothing transitions at all.
    this.updateWindowCollapsed();
    // Closes every card's Mochi gutter, and puts away the faces inside views
    // that were built before the switch was thrown.
    document.body.classList.toggle("no-mochi", State.settings.hideCharacters);
    this.syncSnow();
    // "No Christmas music" means now, not from the next launch; and nothing
    // plays while Notchy is switched off. On the change only: with the setting
    // off the folder still plays it, and saving some other setting must not
    // cut that short.
    const christmasOn = State.settings.christmasMusic && State.settings.enabled;
    if (this.christmasWasOn && !christmasOn) ChristmasMusic.stop();
    this.christmasWasOn = christmasOn;
    // The display's own spot, or the one every display starts from.
    this.applyPosition(this.livePosition());
    this.picker.changed();
    State.notify();
  }

  /**
   * Moves the island to another spot — a corner, a side, anywhere it was put.
   * Rust moves the window on the same event, so the two land together and the
   * user sees one jump, not two.
   */
  private applyPosition(position: string) {
    const was = formOf(this.anchorGeom);
    this.position = position;
    this.anchorGeom = anchorFor(position, this.area.w, this.area.h);
    // Docked, or no longer: the resting bar stands up as a tab, or lies back
    // down, on the open spring — the Mac's `onChange(of: placement.form)`. A
    // carry's form is its own, and an open card is not the resting island.
    if (formOf(this.anchorGeom) !== was && !this.carry && State.mode !== "expanded") {
      this.animateGeometry(false);
    }
    // The stylesheet reads these: anything whose place depends on which edge is
    // the screen edge — the auto-close hairline — keys off them. `free` is the
    // third state: out in the open there is no screen edge to key off, so the
    // rules that press the island into one have to stand down.
    const root = document.documentElement;
    root.dataset.edge = this.anchorGeom.edge;
    root.dataset.align = this.anchorGeom.align;
    root.dataset.hug = this.anchorGeom.hug ?? "free";
    // Docked, the screen edge is a side: what keys off the edge above reads
    // this as well.
    if (this.anchorGeom.dock) root.dataset.dock = this.anchorGeom.dock.side;
    else delete root.dataset.dock;
    this.clearWakeDwell();
    this.positionWakeStrip();
    this.applyGeometry();
    this.dirty = true;
  }

  get panelSize() {
    return { w: PANEL_W, h: PANEL_H };
  }

  get chatHeight() {
    return chatPromptHeight(State.chatHistory.length);
  }
}
