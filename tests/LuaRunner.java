import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Comparator;

import se.krka.kahlua.j2se.J2SEPlatform;
import se.krka.kahlua.luaj.compiler.LuaCompiler;
import se.krka.kahlua.vm.JavaFunction;
import se.krka.kahlua.vm.KahluaTable;
import se.krka.kahlua.vm.KahluaThread;

/** Runs a Lua file in the game's own Lua engine, without the game. Arguments: the Lua file, the mod's Lua folder. */
public class LuaRunner {
    public static void main(String[] args) throws Exception {
        J2SEPlatform platform = J2SEPlatform.getInstance();
        KahluaTable env = platform.newEnvironment();
        KahluaThread thread = new KahluaThread(platform, env);
        thread.debugOwnerThread = Thread.currentThread();
        Path data = Files.createTempDirectory("pzdev-bridge-test");
        env.rawset("MOD_LUA", args[1]);
        env.rawset("print", (JavaFunction) (frame, count) -> {
            System.out.println(frame.get(0));
            return 0;
        });
        env.rawset("readFile", (JavaFunction) (frame, count) -> frame.push(read(Path.of((String) frame.get(0)))));
        env.rawset("readData", (JavaFunction) (frame, count) -> frame.push(read(data.resolve((String) frame.get(0)))));
        env.rawset("writeData", (JavaFunction) (frame, count) -> {
            try {
                Path path = data.resolve((String) frame.get(0));
                Files.createDirectories(path.getParent());
                Files.writeString(path, (String) frame.get(1));
            } catch (IOException e) {
                throw new RuntimeException(e);
            }
            return 0;
        });
        env.rawset("deleteData", (JavaFunction) (frame, count) ->
                frame.push(data.resolve((String) frame.get(0)).toFile().delete()));
        Object[] result = thread.pcall(LuaCompiler.loadstring(read(Path.of(args[0])), args[0], env), new Object[0]);
        try (var paths = Files.walk(data)) {
            paths.sorted(Comparator.reverseOrder()).forEach(path -> path.toFile().delete());
        }
        if (result[0] != Boolean.TRUE) {
            System.out.println("FAILED: " + result[1] + "\n" + result[2]);
            System.exit(1);
        }
    }

    private static String read(Path path) {
        try {
            return Files.readString(path);
        } catch (IOException e) {
            return null;
        }
    }
}
