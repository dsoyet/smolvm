using System;
using System.Net.Sockets;
using System.Threading;
using System.Threading.Tasks;

// Exercise the host forwarder with parallel short connections. Check each echo.
public sealed class EchoLoad : IDisposable {
    readonly CancellationTokenSource stop = new CancellationTokenSource();
    long bytes;
    public long Bytes => Interlocked.Read(ref bytes);
    public readonly Task Completion;

    public EchoLoad(int port) {
        var tasks = new Task[8];
        for (int i = 0; i < tasks.Length; i++)
            tasks[i] = Pump(port, stop.Token);
        Completion = Task.WhenAll(tasks);
    }
    async Task Pump(int port, CancellationToken token) {
        var payload = new byte[65536];
        var received = new byte[payload.Length];
        new Random().NextBytes(payload);
        try {
            while (!token.IsCancellationRequested) {
                using var client = new TcpClient();
                await client.ConnectAsync("127.0.0.1", port, token).ConfigureAwait(false);
                var stream = client.GetStream();
                await stream.WriteAsync(payload, token).ConfigureAwait(false);
                await stream.ReadExactlyAsync(received, token).ConfigureAwait(false);
                if (!payload.AsSpan().SequenceEqual(received))
                    throw new Exception("F10: TCP data mismatch");
                // The reply is complete. Release the local ephemeral port now:
                // 16K loopback sockets in TIME_WAIT can otherwise starve CS64.
                client.LingerState = new LingerOption(true, 0);
                // TcpClient.Dispose would first shut down the NetworkStream
                // gracefully, putting the client into TIME_WAIT anyway.
                client.Client.Close(0);
                Interlocked.Add(ref bytes, payload.Length);
            }
        } catch (OperationCanceledException) when (token.IsCancellationRequested) {
        } catch {
            stop.Cancel();
            throw;
        }
    }
    public void Dispose() {
        stop.Cancel();
        try { Completion.GetAwaiter().GetResult(); }
        finally { stop.Dispose(); }
    }
}
