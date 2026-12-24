package funkin.backend.system;

import funkin.options.Options;
import haxe.io.Bytes;
import lime.graphics.Image;
import lime.graphics.cairo.CairoImageSurface;
import lime.utils.Assets as LimeAssets;
import openfl.display.BitmapData;
import openfl.display3D.Context3D;
import openfl.display3D.textures.TextureBase;
import openfl.geom.Rectangle;

@:access(openfl.display3D.Context3D)
class GPUBitmapData extends BitmapData
{
	public static var MIN_PIXELS:Int = 1024 * 1024;
	public static var mainThread:sys.thread.Thread = null;

	static inline var HEADER_SIZE:Int = 49;
	static inline var SIZE_CHUNK_START:Int = 33;

	var assetID:String;
	var logicalWidth:Int = 0;
	var logicalHeight:Int = 0;

	public static function isAlive(bitmap:BitmapData):Bool
		return bitmap != null && bitmap.width > 0 && (bitmap.readable || bitmap is GPUBitmapData);

	public static function load(id:String, pushToGPU:Bool = true):BitmapData
	{
		if (id == null || !StringTools.endsWith(id.toLowerCase(), ".png"))
			return null;

		var bytes = readBytes(id);
		if (bytes == null || bytes.length < HEADER_SIZE || bytes.get(0) != 0x89 || bytes.get(1) != 0x50)
			return null;

		var width = readInt(bytes, 16);
		var height = readInt(bytes, 20);
		var logicalWidth = width;
		var logicalHeight = height;
		var scaled = readInt(bytes, SIZE_CHUNK_START) == 8 && bytes.getString(SIZE_CHUNK_START + 4, 4) == "fnSz";
		if (scaled)
		{
			logicalWidth = readInt(bytes, SIZE_CHUNK_START + 8);
			logicalHeight = readInt(bytes, SIZE_CHUNK_START + 12);
			if (logicalWidth < width || logicalHeight < height)
				return null;
		}

		var image = Image.fromBytes(bytes);
		if (image == null)
			return null;

		if (!pushToGPU)
		{
			if (scaled)
				image.resize(logicalWidth, logicalHeight);
			return BitmapData.fromImage(image);
		}

		if (!scaled && (!Options.gpuOnlyBitmaps || width * height < MIN_PIXELS))
			return BitmapData.fromImage(image);

		var bitmap = new GPUBitmapData(0, 0, true, 0);
		bitmap.assetID = id;
		bitmap.logicalWidth = logicalWidth;
		bitmap.logicalHeight = logicalHeight;
		bitmap.__fromImage(image);
		return bitmap;
	}

	public static function readBytes(id:String):Bytes
	{
		if (StringTools.startsWith(id, "flixel/") || !LimeAssets.exists(id))
			return null;
		try
		{
			return LimeAssets.getBytes(id);
		}
		catch (e:Dynamic)
		{
			return null;
		}
	}

	static inline function readInt(bytes:Bytes, pos:Int):Int
		return (bytes.get(pos) << 24) | (bytes.get(pos + 1) << 16) | (bytes.get(pos + 2) << 8) | bytes.get(pos + 3);

	@:noCompletion private override function __fromImage(image:Image):Void
	{
		super.__fromImage(image);
		if (!__isValid)
			return;
		readable = false;
		applyLogicalSize();
		rect = new Rectangle(0, 0, width, height);

		if (mainThread != null && sys.thread.Thread.current() == mainThread && FlxG.stage != null && FlxG.stage.context3D != null)
			getTexture(FlxG.stage.context3D);
	}

	function applyLogicalSize():Void
	{
		width = __textureWidth = logicalWidth;
		height = __textureHeight = logicalHeight;
	}

	@:dox(hide) public override function getTexture(context:Context3D):TextureBase
	{
		if (!__isValid)
			return null;
		if (image == null)
		{
			if (__texture != null && __textureContext == context.__context)
				return __texture;
			var bytes = readBytes(assetID);
			var reloaded = bytes != null ? Image.fromBytes(bytes) : null;
			if (reloaded == null)
				return __texture;
			reloaded.format = BGRA32;
			reloaded.premultiplied = true;
			image = reloaded;
		}

		width = image.width;
		height = image.height;
		var texture = super.getTexture(context);
		applyLogicalSize();
		return texture;
	}

	@:dox(hide) public override function getSurface():CairoImageSurface
		return null;
}
