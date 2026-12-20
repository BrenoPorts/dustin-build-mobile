package funkin.backend.assets;

import flixel.util.FlxSignal.FlxTypedSignal;
import funkin.backend.system.MainState;
import haxe.io.Path;
import lime.text.Font;
import openfl.text.Font as OpenFLFont;
import openfl.utils.AssetLibrary;
import openfl.utils.AssetManifest;

using StringTools;
#if MOD_SUPPORT
import sys.FileSystem;
#end


class ModsFolder {
	/**
	 * INTERNAL - Only use when editing source mods!!
	 */
	@:dox(hide) public static var onModSwitch:FlxTypedSignal<String->Void> = new FlxTypedSignal<String->Void>();

	/**
	 * Current mod folder. Will affect `Paths`.
	 */
	public static var currentModFolder:String = null;
	/**
	 * Path to the `mods` folder.
	 */
	public static var modsPath:String = "./mods/";
	/**
	 * Path to the `addons` folder.
	 */
	public static var addonsPath:String = "./addons/";

	/**
	 * If accessing a file as assets/data/global/LIB_mymod.hx should redirect to mymod:assets/data/global.hx
	 */
	public static var useLibFile:Bool = true;

	/**
	 * Whenever its the first time mods has been reloaded.
	 */
	private static var __firstTime:Bool = true;

	/**
	 * Initializes `mods` folder.
	 */
	public static function init() {
		if(!getModsList().contains(Options.lastLoadedMod)) {
			if(Options.lastLoadedMod != null)
				Logs.warn("Mod \"" + Options.lastLoadedMod + "\" not found in mods list, switching to base game!");
			Options.lastLoadedMod = null;
		}
	}

	/**
	 * Switches mod - unloads all the other mods, then load this one.
	 * @param libName
	 */
	public static function switchMod(mod:String) {
		Options.lastLoadedMod = currentModFolder = mod;
		funkin.backend.system.modules.AntiCrash.reset();
		reloadMods();
		if(mod == null) {
			mod = "(default)";
		}
		Logs.traceColored([
			Logs.logText('Switched to mod: '),
			Logs.logText(mod, GREEN)
		], VERBOSE);
	}

	public static function reloadMods() {
		if (!__firstTime)
			FlxG.switchState(new MainState());
		__firstTime = false;
	}

	/**
	 * Loads a mod library from the specified path. Supports folders and zips.
	 * @param modName Name of the mod
	 * @param force Whenever the mod should be reloaded if it has already been loaded
	 */
	public static function loadModLib(path:String, force:Bool = false, ?modName:String) {
		#if (MOD_SUPPORT && NO_STORAGE)
		var embeddedName = Path.withoutDirectory(Path.removeTrailingSlashes(path));
		if (getEmbeddedModsList().contains(embeddedName))
			return prepareModLibrary(path.toLowerCase(), new EmbeddedAssetsLibrary(Paths.assetsTree.base, path.toLowerCase(), 'mods/$embeddedName/', modName != null ? modName : embeddedName), force, MODS);
		#end
		#if MOD_SUPPORT
		if (FileSystem.exists('$path.zip'))
			return loadLibraryFromZip('$path'.toLowerCase(), '$path.zip', force, modName);
		else
			return loadLibraryFromFolder('$path'.toLowerCase(), '$path', force, modName);

		#else
		return null;
		#end
	}

	#if NO_STORAGE
	static var __embeddedMods:Array<String> = null;
	static var __embeddedModRoots:Array<String> = [];

	public static function getEmbeddedModsList():Array<String> {
		if (__embeddedMods != null) return __embeddedMods;
		__embeddedMods = [];
		var ids:Array<String> = [];
		try {
			if (Paths.assetsTree != null && Paths.assetsTree.base != null)
				ids = Paths.assetsTree.base.list(null);
		} catch (e:Dynamic) {}
		if (ids == null || ids.length == 0) {
			try {
				var library = lime.utils.Assets.getLibrary("default");
				if (library != null) ids = library.list(null);
			} catch (e:Dynamic) {}
		}
		try {
			for (id in ids) {
				if (id == null || !id.startsWith("mods/")) continue;
				var slash = id.indexOf("/", 5);
				if (slash < 0) continue;
				var name = id.substring(5, slash);
				if (!__embeddedMods.contains(name)) __embeddedMods.push(name);
				var rest = id.substr(slash + 1);
				if (!__embeddedModRoots.contains(name) && (rest.startsWith("data/") || rest.startsWith("songs/")))
					__embeddedModRoots.push(name);
			}
		} catch (e:Dynamic) {}
		__embeddedMods.sort((a, b) -> Reflect.compare(a.toLowerCase(), b.toLowerCase()));
		return __embeddedMods;
	}
	#end

	public static function isModFolder(mod:String):Bool {
		if (mod == null || mod.length == 0) return false;
		#if NO_STORAGE
		if (getEmbeddedModsList().contains(mod)) return __embeddedModRoots.contains(mod);
		#end
		#if MOD_SUPPORT
		var root = modsPath + mod + "/";
		if (FileSystem.isDirectory(modsPath + mod))
			return FileSystem.isDirectory(root + "data") || FileSystem.isDirectory(root + "songs");
		return FileSystem.exists(modsPath + mod + ".zip");
		#else
		return false;
		#end
	}

	public static function detectMod():String {
		#if MOD_SUPPORT
		var mods = getModsList();
		for (mod in mods)
			if (isModFolder(mod))
				return mod;
		if (mods.length > 0) return mods[0];
		#end
		return null;
	}

	public static function getModsList():Array<String> {
		var mods:Array<String> = [];
		#if (MOD_SUPPORT && NO_STORAGE)
		for (mod in getEmbeddedModsList()) mods.push(mod);
		return mods;
		#end
		#if MOD_SUPPORT
		if (!FileSystem.exists(modsPath)) {
			// Mods directory does not exist yet, create it
			FileSystem.createDirectory(modsPath);
		}
		
		final modsList:Array<String> = FileSystem.readDirectory(modsPath);

		if (modsList == null || modsList.length <= 0)
			return mods;

		for (modFolder in modsList) {
			if (FileSystem.isDirectory(modsPath + modFolder)) {
				mods.push(modFolder);
			} else {
				var ext = Path.extension(modFolder).toLowerCase();
				switch(ext) {
					case 'zip':
						// is a zip mod!!
						mods.push(Path.withoutExtension(modFolder));
				}
			}
		}
		#end
		return mods;
	}
	public static function getLoadedModsLibs(skipTranslated:Bool = false):Array<IModsAssetLibrary> {
		var libs = [];
		for (i in Paths.assetsTree.libraries) {
			var l = AssetsLibraryList.getCleanLibrary(i);
			#if TRANSLATIONS_SUPPORT
			if(skipTranslated && (l is TranslatedAssetLibrary)) continue;
			#end
			if (l is ScriptedAssetLibrary || l is IModsAssetLibrary) libs.push(cast(l, IModsAssetLibrary));
		}
		return libs;
	}
	public static function getLoadedMods(skipTranslated:Bool = false):Array<String>
		return [for (modLib in getLoadedModsLibs(skipTranslated)) modLib.modName];

	public static function prepareLibrary(libName:String, force:Bool = false) {
		var assets:AssetManifest = new AssetManifest();
		assets.name = libName;
		assets.version = 2;
		assets.libraryArgs = [];
		assets.assets = [];

		return AssetLibrary.fromManifest(assets);
	}

	public static function registerFont(font:Font) {
		if (font == null) return null;
		var openflFont = new OpenFLFont();
		@:privateAccess
		openflFont.__fromLimeFont(font);
		OpenFLFont.registerFont(openflFont);
		return font;
	}

	public static function prepareModLibrary(libName:String, lib:IModsAssetLibrary, force:Bool = false, ?tag:AssetSource) {
		var openLib = prepareLibrary(libName, force);
		lib.prefix = 'assets/';
		if (tag == MODS && lib is ModsFolderLibrary)
			cast(lib, ModsFolderLibrary).guarded = true;
		@:privateAccess
		openLib.__proxy = cast(lib, lime.utils.AssetLibrary);
		if (tag != null) {
			openLib.tag = tag;
			cast(lib, lime.utils.AssetLibrary).tag = tag;
		}
		return openLib;
	}

	#if MOD_SUPPORT
	public static function loadLibraryFromFolder(libName:String, folder:String, force:Bool = false, ?modName:String, ?tag:AssetSource = MODS) {
		return prepareModLibrary(libName, new ModsFolderLibrary(folder, libName, modName), force, tag);
	}

	public static function loadLibraryFromZip(libName:String, zipPath:String, force:Bool = false, ?modName:String, ?tag:AssetSource = MODS) {
		return prepareModLibrary(libName, new ZipFolderLibrary(zipPath, libName, modName), force, tag);
	}
	#end
}
