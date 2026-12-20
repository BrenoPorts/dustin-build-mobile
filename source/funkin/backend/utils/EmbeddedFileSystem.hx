package funkin.backend.utils;

#if sys
import funkin.backend.assets.AssetSource;
import haxe.io.Path;
import sys.FileSystem;
import sys.FileStat;

using StringTools;

@:keep
class EmbeddedFileSystem
{
	static function normalize(path:String):String
	{
		if (path == null)
			return "";
		path = path.replace("\\", "/");
		while (path.indexOf("//") >= 0)
			path = path.replace("//", "/");
		while (path.startsWith("./"))
			path = path.substr(2);
		return path;
	}

	static function toAssetPath(path:String):String
	{
		var root = normalize(Paths.getAssetsRoot());
		if (root.endsWith("/"))
			root = root.substr(0, root.length - 1);
		var target = normalize(path);
		if (target == root)
			return "assets/";
		if (target.startsWith(root + "/"))
			return "assets/" + target.substr(root.length + 1);
		return null;
	}

	static function hasEntries(asset:String):Bool
	{
		if (!asset.endsWith("/"))
			asset += "/";
		try
		{
			return Paths.assetsTree.getFiles(asset, BOTH).length > 0 || Paths.assetsTree.getFolders(asset, BOTH).length > 0;
		}
		catch (e:Dynamic) {}
		return false;
	}

	public static function exists(path:String):Bool
	{
		if (FileSystem.exists(path))
			return true;
		var asset = toAssetPath(path);
		if (asset == null)
			return false;
		var file = asset.endsWith("/") ? asset.substr(0, asset.length - 1) : asset;
		return openfl.utils.Assets.exists(file) || hasEntries(asset);
	}

	public static function isDirectory(path:String):Bool
	{
		if (FileSystem.exists(path))
			return FileSystem.isDirectory(path);
		var asset = toAssetPath(path);
		return asset != null && hasEntries(asset);
	}

	public static function readDirectory(path:String):Array<String>
	{
		if (FileSystem.exists(path) && FileSystem.isDirectory(path))
			return FileSystem.readDirectory(path);
		var asset = toAssetPath(path);
		if (asset == null)
			return [];
		if (!asset.endsWith("/"))
			asset += "/";
		var result:Array<String> = [];
		try
		{
			for (folder in Paths.assetsTree.getFolders(asset, BOTH))
				if (!result.contains(folder))
					result.push(folder);
			for (file in Paths.assetsTree.getFiles(asset, BOTH))
				if (!result.contains(file))
					result.push(file);
		}
		catch (e:Dynamic) {}
		return result;
	}

	public static function stat(path:String):FileStat
		return FileSystem.stat(path);

	public static function fullPath(relPath:String):String
		return FileSystem.fullPath(relPath);

	public static function absolutePath(relPath:String):String
		return FileSystem.absolutePath(relPath);

	public static function createDirectory(path:String):Void
		FileSystem.createDirectory(path);

	public static function deleteFile(path:String):Void
		FileSystem.deleteFile(path);

	public static function deleteDirectory(path:String):Void
		FileSystem.deleteDirectory(path);

	public static function rename(path:String, newPath:String):Void
		FileSystem.rename(path, newPath);
}
#end
