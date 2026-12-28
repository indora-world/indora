// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

package world.indora.app;

import android.Manifest;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.provider.OpenableColumns;
import android.provider.Settings;

import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.UsedByGodot;

/**
 * Starts the game's Rust library from Java. Bluetooth (btleplug) needs the app's
 * class loader, which is only at hand in a call coming from Java. Also answers
 * what the game cannot ask Android itself.
 */
public class IndoraPlugin extends GodotPlugin {
    public IndoraPlugin(Godot godot) {
        super(godot);
        System.loadLibrary("indora_native");
        nativeInit();
    }

    @Override
    public String getPluginName() {
        return "Indora";
    }

    /** The file name behind an address from Android's file picker, or "". */
    @UsedByGodot
    public String displayName(String uri) {
        try (Cursor c = getActivity().getContentResolver().query(Uri.parse(uri),
                new String[] {OpenableColumns.DISPLAY_NAME}, null, null, null)) {
            return c != null && c.moveToFirst() && !c.isNull(0) ? c.getString(0) : "";
        } catch (RuntimeException e) {
            return "";
        }
    }

    /** Whether Android shows its Bluetooth question again after a refusal. */
    @UsedByGodot
    public boolean asksForBluetoothAgain() {
        return getActivity().shouldShowRequestPermissionRationale(
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
                        ? Manifest.permission.BLUETOOTH_SCAN
                        : Manifest.permission.ACCESS_FINE_LOCATION);
    }

    /** Opens the system's page about this app, where its permissions are. */
    @UsedByGodot
    public void openAppSettings() {
        getActivity().startActivity(new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package", getActivity().getPackageName(), null)));
    }

    private native boolean nativeInit();
}
