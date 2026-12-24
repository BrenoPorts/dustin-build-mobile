package funkin.backend.system;

import sys.io.File;
import sys.FileSystem;
import flixel.addons.transition.FlxTransitionSprite.GraphicTransTileDiamond;
import flixel.addons.transition.FlxTransitionableState;
import flixel.addons.transition.TransitionData;
import flixel.graphics.FlxGraphic;
import flixel.math.FlxPoint;
import flixel.math.FlxRect;
import flixel.system.ui.FlxSoundTray;
import funkin.backend.assets.AssetsLibraryList;
import funkin.backend.assets.ModsFolder;
import funkin.backend.assets.AssetSource;
import funkin.backend.system.framerate.SystemInfo;
import funkin.backend.system.modules.*;
import funkin.editors.SaveWarning;
import openfl.Assets;
import openfl.Lib;
import openfl.display.Sprite;
import openfl.text.TextFormat;
import openfl.utils.AssetLibrary;

#if ALLOW_MULTITHREADING
import sys.thread.Thread;
#end

class Main extends Sprite
{
	public static var instance:Main;

	public static var modToLoad:String = null;
	public static var forceGPUOnlyBitmapsOff:Bool = #if desktop false #else true #end;
	public static var noTerminalColor:Bool = false;
	public static var verbose:Bool = false;

	public static var scaleMode:FunkinRatioScaleMode;
	#if !web
	public static var framerateSprite:funkin.backend.system.framerate.Framerate;
	#end

	var gameWidth:Int = 1280; // Width of the game in pixels (might be less / more in actual pixels).
	var gameHeight:Int = 720; // Height of the game in pixels (might be less / more in actual pixels).
	var skipSplash:Bool = true; // Whether to skip the flixel splash screen that appears in release mode.
	var startFullscreen:Bool = false; // Whether to start the game in fullscreen on desktop targets

	public static var game:FunkinGame;

	/**
	 * The time since the game was focused last time in seconds.
	 */
	public static var timeSinceFocus(get, never):Float;
	public static var time:Int = 0;

	// You can pretty much ignore everything from here on - your code should go in your states.

	#if ALLOW_MULTITHREADING
	public static var gameThreads:Array<Thread> = [];
	#end

	public static function preInit() {
		funkin.backend.utils.NativeAPI.registerAsDPICompatible();
		funkin.backend.system.CommandLineHandler.parseCommandLine(Sys.args());
		funkin.backend.system.Main.fixWorkingDirectory();
	}

	public function new()
	{
		super();

		instance = this;

		CrashHandler.init();

		#if mobile
		GPUBitmapData.mainThread = sys.thread.Thread.current();
		#end

		funkin.backend.system.framerate.Framerate.fontName = Paths.getFontName(Paths.font("DTM-Mono.ttf"));
		addChild(game = new FunkinGame(gameWidth, gameHeight, MainState, Options.framerate, Options.framerate, skipSplash, startFullscreen));

		#if !web
		addChild(framerateSprite = new funkin.backend.system.framerate.Framerate());
		SystemInfo.init();
		#end

		#if mobile
		initMobile();
		#end
	}

	@:dox(hide)
	public static var audioDisconnected:Bool = false;

	public static var changeID:Int = 0;
	public static var pathBack = #if (windows || linux)
			"../../../../"
		#elseif mac
			"../../../../../../../"
		#else
			"../../../../"
		#end;
	public static var startedFromSource:Bool = #if TEST_BUILD true #else false #end;


	private static var __threadCycle:Int = 0;
	public static function execAsync(func:Void->Void) {
		#if ALLOW_MULTITHREADING
		var thread = gameThreads[(__threadCycle++) % gameThreads.length];
		thread.events.run(func);
		#else
		func();
		#end
	}

	private static function getTimer():Int {
		return time = Lib.getTimer();
	}

	public static function loadGameSettings() {
		WindowUtils.init();
		SaveWarning.init();
		MemoryUtil.init();
		@:privateAccess
		FlxG.game.getTimer = getTimer;
		#if ALLOW_MULTITHREADING
		for(i in 0...4)
			gameThreads.push(Thread.createWithEventLoop(function() {Thread.current().events.promise();}));
		#end
		FunkinCache.init();
		Paths.assetsTree = new AssetsLibraryList();

		#if UPDATE_CHECKING
		funkin.backend.system.updating.UpdateUtil.init();
		#end
		ShaderResizeFix.init();
		Logs.init();
		Paths.init();

		hscript.Interp.importRedirects = funkin.backend.scripting.Script.getDefaultImportRedirects();

		#if GLOBAL_SCRIPT
		funkin.backend.scripting.GlobalScript.init();
		#end

		var lib = new AssetLibrary();
		@:privateAccess
		lib.__proxy = Paths.assetsTree;
		Assets.registerLibrary('default', lib);

		funkin.options.PlayerSettings.init();
		Options.load();
		#if mobile
		funkin.backend.system.framerate.Framerate.debugMode = 0;
		Options.devMode = false;
		#end
		funkin.backend.system.modules.AntiCrash.init();
		funkin.backend.utils.ScreenUtil.init();

		FlxG.fixedTimestep = false;

		FlxG.scaleMode = scaleMode = new FunkinRatioScaleMode();

		Conductor.init();
		AudioSwitchFix.init();
		EventManager.init();
		funkin.mobile.TouchUtil.init();
		#if mobile
		funkin.mobile.TouchPointerPlugin.initialize();
		funkin.mobile.ExternalInput.init();
		#end
		FlxG.signals.focusGained.add(onFocus);
		FlxG.signals.preStateSwitch.add(onStateSwitch);
		FlxG.signals.postStateSwitch.add(onStateSwitchPost);

		FlxG.mouse.useSystemCursor = true;
		#if DARK_MODE_WINDOW
		if(funkin.backend.utils.NativeAPI.hasVersion("Windows 10")) funkin.backend.utils.NativeAPI.redrawWindowHeader();
		#end

		ModsFolder.init();
		#if MOD_SUPPORT
		#if !NO_STORAGE
		if (modToLoad == null && FileSystem.exists("mods/autoload.txt"))
			modToLoad = File.getContent("mods/autoload.txt").trim();
		#end
		if (modToLoad == null || modToLoad.length == 0 || !ModsFolder.getModsList().contains(modToLoad))
			modToLoad = ModsFolder.detectMod();

		ModsFolder.switchMod(modToLoad.getDefault(Options.lastLoadedMod));
		#end

		initTransition();
	}

	#if mobile
	function initMobile() {
		FlxG.signals.preStateCreate.add((state) -> {
			if (state != null) Logs.trace('Creating state: ' + Type.getClassName(Type.getClass(state)), VERBOSE);
			FunkinRatioScaleMode.updateForState(state);
		});
		applyImmersive();
		updateMobileFramerateScale();
		Lib.current.stage.addEventListener(openfl.events.Event.RESIZE, (_) -> updateMobileFramerateScale());
		Lib.current.stage.addEventListener(openfl.events.MouseEvent.MOUSE_DOWN, (_) -> recoverFocus());
		Lib.current.stage.addEventListener(openfl.events.Event.ACTIVATE, (_) -> {
			recoverFocus();
			scheduleScreenRefresh();
		});
		FlxG.signals.focusGained.add(scheduleScreenRefresh);
		FlxG.signals.postUpdate.add(checkScreenSize);
	}

	public static var safeInsetLeft:Float = 0;
	public static var safeInsetTop:Float = 0;
	public static var safeInsetRight:Float = 0;
	public static var safeInsetBottom:Float = 0;
	public static var framerateBaseScale:Float = 1;

	static function updateSafeInsets() {
		#if android
		try {
			var info = androidmanager.view.Window.info;
			var cutout = info != null ? info.displayCutout : null;
			if (cutout == null) return;
			safeInsetLeft = Math.max(0, cutout.left);
			safeInsetTop = Math.max(0, cutout.top);
			safeInsetRight = Math.max(0, cutout.right);
			safeInsetBottom = Math.max(0, cutout.bottom);
		} catch (_:Dynamic) {}
		#end
	}

	static function updateMobileFramerateScale() {
		if (framerateSprite == null || Lib.current.stage == null) return;
		updateSafeInsets();
		funkin.backend.system.framerate.Framerate.offset.x = 0;
		var gameScale:Float = FlxG.scaleMode != null ? FlxG.scaleMode.scale.y : Lib.current.stage.stageHeight / 720;
		if (gameScale <= 0 || Math.isNaN(gameScale)) gameScale = 1;
		framerateBaseScale = FlxMath.bound(gameScale * 0.8, 0.6, 2.4);
		framerateSprite.scaleX = framerateSprite.scaleY = framerateBaseScale;
	}

	static function applyImmersive() {
		#if android
		try {
			androidmanager.view.Window.setLayoutInCutout(true);
			androidmanager.view.Window.immersive = true;
		} catch (_:Dynamic) {}
		#end
	}

	static function scheduleScreenRefresh() {
		applyImmersive();
		refreshScreen();
		for (delay in [100, 300, 800, 1500])
			haxe.Timer.delay(refreshScreen, delay);
	}

	static function syncNativeWindowSize():Bool @:privateAccess {
		#if lime_cffi
		var window = lime.app.Application.current != null ? lime.app.Application.current.window : null;
		if (window == null || window.__backend == null || window.__backend.handle == null) return false;
		try {
			var handle = window.__backend.handle;
			var width:Int = lime._internal.backend.native.NativeCFFI.lime_window_get_width(handle);
			var height:Int = lime._internal.backend.native.NativeCFFI.lime_window_get_height(handle);
			var scale:Float = lime._internal.backend.native.NativeCFFI.lime_window_get_scale(handle);
			if (width <= 0 || height <= 0) return false;
			var changed = width != window.__width || height != window.__height || (scale > 0 && scale != window.__scale);
			if (!changed) return false;
			Logs.trace('[Screen] Window size was ${window.__width}x${window.__height}@${window.__scale}, actual ${width}x${height}@${scale}', WARNING);
			window.__width = width;
			window.__height = height;
			if (scale > 0) window.__scale = scale;
			window.onResize.dispatch(width, height);
			return true;
		} catch (_:Dynamic) {}
		#end
		return false;
	}

	static var screenCheckTimer:Float = 0;

	static function refreshScreen() @:privateAccess {
		var stage = Lib.current.stage;
		if (stage == null || stage.window == null) return;
		try {
			syncNativeWindowSize();
			stage.__resize();
			if (FlxG.game != null) FlxG.game.onResize(null);
			updateMobileFramerateScale();
		} catch (_:Dynamic) {}
	}

	static function checkScreenSize() {
		var stage = Lib.current.stage;
		if (stage == null || FlxG.scaleMode == null) return;
		screenCheckTimer += FlxG.elapsed;
		if (screenCheckTimer >= 0.5) {
			screenCheckTimer = 0;
			if (syncNativeWindowSize()) {
				refreshScreen();
				return;
			}
		}
		@:privateAccess
		var device = FlxG.scaleMode.deviceSize;
		if (device == null) return;
		if (Std.int(device.x) != stage.stageWidth || Std.int(device.y) != stage.stageHeight)
			refreshScreen();
	}

	static function recoverFocus() @:privateAccess {
		if (FlxG.game != null && FlxG.game._lostFocus)
			FlxG.game.onFocus(null);
	}
	#end

	public static function refreshAssets() @:privateAccess {
		FunkinCache.instance.clearSecondLayer();

		var game = FlxG.game;
		var daSndTray = Type.createInstance(game._customSoundTray = funkin.menus.ui.FunkinSoundTray, []);
		var index:Int = game.numChildren - 1;

		if(game.soundTray != null)
		{
			var newIndex:Int = game.getChildIndex(game.soundTray);
			if(newIndex != -1) index = newIndex;
			game.removeChild(game.soundTray);
			game.soundTray.__cleanup();
		}

		game.addChildAt(game.soundTray = daSndTray, index);
	}

	public static function initTransition() {
		var diamond:FlxGraphic = FlxGraphic.fromClass(GraphicTransTileDiamond);
		diamond.persist = true;
		diamond.destroyOnNoUse = false;

		FlxTransitionableState.defaultTransIn = new TransitionData(FADE, 0xFF000000, 1, new FlxPoint(0, -1), {asset: diamond, width: 32, height: 32},
			new FlxRect(-200, -200, FlxG.width * 1.4, FlxG.height * 1.4));
		FlxTransitionableState.defaultTransOut = new TransitionData(FADE, 0xFF000000, 0.7, new FlxPoint(0, 1),
			{asset: diamond, width: 32, height: 32}, new FlxRect(-200, -200, FlxG.width * 1.4, FlxG.height * 1.4));
	}

	public static function onFocus() {
		_tickFocused = FlxG.game.ticks;
	}

	private static function onStateSwitch() {
		scaleMode.resetSize();
	}

	private static function onStateSwitchPost() {
		// manual asset clearing since base openfl one does'nt clear lime one
		// does'nt clear bitmaps since flixel fork does it auto

		@:privateAccess {
			// clear uint8 pools
			for(length=>pool in openfl.display3D.utils.UInt8Buff._pools) {
				for(b in pool.clear())
					b.destroy();
			}

			openfl.display3D.utils.UInt8Buff._pools.clear();
		}

		MemoryUtil.clearMajor();
	}

	public static var noCwdFix:Bool = false;
	public static function fixWorkingDirectory() {
		#if windows
		if (!noCwdFix && !sys.FileSystem.exists('manifest/default.json')) {
			Sys.setCwd(haxe.io.Path.directory(Sys.programPath()));
		}
		#elseif (mobile || switch)
		StorageUtil.init();
		#end
	}

	private static var _tickFocused:Float = 0;
	public static function get_timeSinceFocus():Float {
		return (FlxG.game.ticks - _tickFocused) / 1000;
	}
}
