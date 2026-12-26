// Fixtures copied verbatim from Android's `LyricsParserTest.kt` (Kotlin raw strings without `trimIndent()`, so the
// indentation is part of the text, exactly as in the Android tests). Generated from the Kotlin source to keep look-alike
// characters intact (e.g. the Cyrillic "е" in "dеr" and the fullwidth colon in "by：").

enum AndroidLyricsFixtures {
    static let rawLyrics = """

        [00:00.00]by RentAnAdviser.com
        [00:36.60]Manches sollte, manches nicht
        [00:40.60]Wir sehen, doch sind wir blind
        [00:44.50]Wir werfen Schatten ohne Licht
        [00:52.40]Nach uns wird es vorher geben
        [00:56.40]Aus der Jugend wird schon Not
        [01:00.10]Wir sterben weiter, bis wir leben
        [01:03.90]Sterben lebend in den Tod
        [01:07.80]Dem Ende treiben wir entgegen
        [01:11.80]Keine Rast, nur vorwärts streben
        [01:15.70]Am Ufer winkt Unendlichkeit
        [01:18.70]Gefangen so im Fluss dеr Zeit
        [01:26.60]Bitte bleib stеh'n, bleib steh'n
        [01:31.30]Zeit
        [01:33.80]Das soll immer so weitergeh'n
        [01:56.70]Warmer Körper ist bald kalt
        [02:00.80]Zukunft kann man nicht beschwör'n
        [02:04.60]Duldet keinen Aufenthalt
        [02:08.20]Erschaffen und sogleich zerstör'n
        [02:12.30]Ich liege hier in deinen Armen
        [02:16.40]Ach, könnt es doch für immer sein!
        [02:19.80]Doch die Zeit kennt kein Erbarmen
        [02:24.20]Schon ist der Moment vorbei
        [02:39.60]Zeit
        [02:42.00]Bitte bleib steh'n, bleib steh'n
        [02:47.60]Zeit
        [02:50.00]Das soll immer so weitergeh'n
        [02:55.30]Zeit
        [02:57.40]Es ist so schön, so schön
        [03:03.00]Ein jeder kennt
        [03:06.30]Den perfekten Moment
        [03:34.30]Zeit
        [03:37.10]Bitte bleib steh'n, bleib steh'n
        [03:49.60]Wenn unsre Zeit gekommen ist, dann ist es Zeit zu geh'n
        [03:57.80]Aufhör'n, wenn's am schönsten ist, die Uhren bleiben steh'n
        [04:05.50]So perfekt ist der Moment, doch weiter läuft die Zeit
        [04:13.20]Augenb****, verweile doch, ich bin noch nicht bereit
        [04:21.10]Zeit
        [04:24.10]Bitte bleib steh'n, bleib steh'n
        [04:29.10]Zeit
        [04:31.40]Das soll immer so weitergeh'n
        [04:36.70]Zeit
        [04:39.10]Es ist so schön, so schön
        [04:45.00]Ein jeder kennt
        [04:48.10]Den perfekten Moment
        [04:55.20]by RentAnAdviser.com
    
"""

    static let rawLyricsAdv1 = """

        [00:00.00]By RentAnAdviser.com
        [00:00.00]
        [01:00.00]So close no matter how far
        [01:04.50]
        [01:05.10]Couldn't be much more from the heart
        [01:09.80]
        [01:10.40]Forever trusting who we are
        [01:14.80]
        [01:15.30]And nothing else matters
        [01:21.10]
        [01:22.90]Never opened myself this way
        [01:27.50]
        [01:27.90]Life is ours, we live it our way
        [01:32.20]
        [01:32.50]All these words I don't just say
        [01:37.40]
        [01:38.10]And nothing else matters
        [01:42.80]
        [01:45.00]Trust I seek and I find in you
        [01:50.40]
        [01:50.70]Every day for us something new
        [01:55.40]
        [01:55.80]Open mind for a different view
        [02:00.30]
        [02:00.80]And nothing else matters
        [02:05.20]
        [02:08.30]Never cared for what they do
        [02:12.90]
        [02:13.50]Never cared for what they know
        [02:18.30]But I know
        [02:22.00]
        [02:24.70]So close no matter how far
        [02:29.20]
        [02:29.60]Couldn't be much more from the heart
        [02:35.20]Forever trusting who we are
        [02:40.10]And nothing else matters
        [02:44.40]
        [02:47.50]Never cared for what they do
        [02:52.00]
        [02:52.60]Never cared for what they know
        [02:57.40]But I know
        [03:01.20]
        [03:44.10]I never opened myself this way
        [03:48.90]
        [03:49.30]Life is ours, we live it our way
        [03:53.80]
        [03:54.00]All these words I don't just say
        [03:58.70]
        [03:59.40]And nothing else matters
        [04:04.70]
        [04:06.50]Trust I seek and I find in you
        [04:11.10]
        [04:12.10]Every day for us something new
        [04:16.50]
        [04:17.10]Open mind for a different view
        [04:21.30]
        [04:22.10]And nothing else matters
        [04:27.60]
        [04:29.70]Never cared for what they say
        [04:33.90]
        [04:34.70]Never cared for games they play
        [04:38.90]
        [04:39.80]Never cared for what they do
        [04:44.10]
        [04:44.90]Never cared for what they know
        [04:49.70]And I know
        [04:53.30]
        [05:23.80]So close no matter how far
        [05:28.70]
        [05:28.90]Couldn't be much more from the heart
        [05:33.50]
        [05:34.30]Forever trusting who we are
        [05:38.40]
        [05:39.10]No nothing else matters
        [05:43.80]
        [05:44.80]By RentAnAdviser.com
        [05:53.80]
    
"""

    static let rawLyricsAdv2 = """

        [ti:Monday]
[ar:Imagine Dragons]
[al:Mercury - Act 1]
[by:]

[00:00.49]<00:00.49>Monday - <00:00.67>Imagine <00:00.85>Dragons<00:01.07>
[00:01.29]<00:01.29>Lyrics <00:01.49>by：<00:01.67>Dan <00:01.86>Reynolds/<00:02.04>Wayne <00:02.23>Sermon/<00:02.42>Ben <00:02.63>McKee/<00:02.83>Daniel <00:03.01>Platzman/<00:03.20>Andrew <00:03.41>Tolman<00:03.69>
[00:03.91]<00:03.91>Composed <00:04.10>by：<00:04.30>Dan <00:04.50>Reynolds/<00:04.70>Wayne <00:04.89>Sermon/<00:05.11>Ben <00:05.32>McKee/<00:05.52>Daniel <00:05.71>Platzman/<00:05.92>Andrew <00:06.09>Tolman<00:06.24>
[00:13.24]<00:13.24>When <00:13.44>you're <00:13.60>down <00:13.96>on <00:14.76>your <00:14.95>luck<00:15.24>
[00:15.89]<00:15.89>I <00:16.12>take <00:16.39>them <00:16.59>hands <00:16.89>and <00:17.21>I <00:17.34>turn <00:17.54>it <00:17.68>up<00:18.03>
[00:18.57]<00:18.57>When <00:18.74>you're <00:18.95>face <00:19.38>to <00:20.13>the <00:20.32>floor<00:20.78>
[00:21.25]<00:21.25>I <00:21.44>turn <00:21.73>the <00:21.92>dial <00:22.27>turn <00:22.47>it <00:22.60>up <00:22.93>more<00:24.97>
[00:25.27]<00:25.27>I'm <00:25.60>here <00:26.02>for <00:26.30>you <00:27.21>will <00:27.98>ya <00:28.26>be <00:28.74>there <00:28.98>for <00:29.24>me <00:29.55>too<00:30.56>
[00:31.56]<00:31.56>Ooh<00:33.11>
[00:34.89]<00:34.89>I <00:34.92>believe<00:35.27>
[00:35.27]<00:35.27>I <00:35.56>believe<00:35.75>
[00:35.92]<00:35.92>In <00:36.08>the <00:36.28>cause<00:36.60>
[00:36.60]<00:36.60>In <00:36.75>the <00:36.96>cause<00:37.12>
[00:37.32]<00:37.32>I'm <00:37.48>pound-<00:37.77>for-<00:37.93>pound <00:38.24>baby <00:38.56>turn <00:38.73>it <00:38.94>on<00:39.45>
[00:40.14]<00:40.14>A <00:40.32>million <00:40.71>calls <00:40.90>will <00:41.04>never <00:41.29>do <00:41.55>I'll <00:41.69>never <00:41.94>get <00:42.17>enough <00:42.39>of <00:42.60>you<00:43.01>
[00:43.45]<00:43.45>I'll <00:43.63>never <00:44.10>get <00:44.46>enough <00:45.08>of <00:45.60>you<00:46.25>
[00:48.73]<00:48.73>You <00:48.97>are <00:49.21>my <00:49.59>Monday <00:50.25>you're <00:50.57>the <00:50.92>best <00:51.54>day <00:52.26>of <00:52.96>the <00:53.32>week<00:53.81>
[00:54.03]<00:54.03>So <00:54.31>underrated <00:55.58>and <00:55.93>a <00:56.25>brand <00:56.96>new <00:57.58>start<00:58.94>
[00:59.28]<00:59.28>Don't <00:59.56>care <00:59.91>what <01:00.24>all <01:00.56>the <01:00.91>kids <01:01.41>say<01:01.95>
[01:02.14]<01:02.14>You've <01:02.35>got <01:02.56>the <01:02.87>key <01:03.23>to <01:03.53>my <01:03.99>heart <01:04.64>ooh<01:08.12>
[01:09.17]<01:09.17>When <01:09.36>you <01:09.56>call<01:09.76>
[01:09.93]<01:09.93>When <01:10.08>you <01:10.24>call<01:10.45>
[01:10.63]<01:10.63>On <01:10.78>the <01:10.96>phone<01:11.27>
[01:11.27]<01:11.27>On <01:11.44>the <01:11.59>phone<01:11.82>
[01:12.00]<01:12.00>I <01:12.16>never <01:12.50>let <01:12.81>you <01:12.95>hear <01:13.09>the <01:13.27>dial <01:13.58>tone<01:13.91>
[01:14.25]<01:14.25>Beep<01:14.58>
[01:14.77]<01:14.77>I <01:14.91>believe<01:15.25>
[01:15.25]<01:15.25>I <01:15.52>believe<01:15.74>
[01:15.90]<01:15.90>In <01:16.08>your <01:16.27>touch<01:16.58>
[01:16.58]<01:16.58>In <01:16.75>your <01:16.94>touch<01:17.14>
[01:17.32]<01:17.32>I <01:17.50>know <01:17.71>I <01:17.88>can <01:18.15>be <01:18.42>a <01:18.58>little <01:18.88>much<01:20.94>
[01:21.25]<01:21.25>I'm <01:21.60>there <01:21.93>for <01:22.19>you <01:23.17>will <01:23.89>ya <01:24.02>be <01:24.52>there <01:24.88>for <01:25.26>me <01:25.62>too<01:26.75>
[01:27.71]<01:27.71>Ooh<01:28.82>
[01:31.38]<01:31.38>You <01:31.60>are <01:31.89>my <01:32.25>Monday<01:32.50>
[01:32.50]<01:32.50>You <01:32.66>are <01:32.82>my <01:33.02>Monday<01:33.23>
[01:33.23]<01:33.23>You're <01:33.39>the <01:33.64>best <01:34.28>day <01:34.90>of <01:35.28>the <01:35.43>week<01:35.59>
[01:35.59]<01:35.59>Best <01:35.76>day <01:35.94>of <01:36.12>the <01:36.28>week<01:36.49>
[01:36.68]<01:36.68>So <01:36.92>underrated<01:38.06>
[01:38.25]<01:38.25>So <01:38.47>underrated<01:38.62>
[01:38.62]<01:38.62>And <01:38.79>a <01:39.00>brand <01:39.59>new <01:40.22>start<01:40.71>
[01:40.87]<01:40.87>Brand <01:41.04>new <01:41.29>start<01:41.67>
[01:41.99]<01:41.99>Don't <01:42.25>care <01:42.55>what <01:42.90>all <01:43.21>the <01:43.58>kids <01:43.99>say<01:44.17>
[01:44.17]<01:44.17>Never <01:44.32>care<01:44.55>
[01:44.75]<01:44.75>You've <01:44.93>got <01:45.19>the <01:45.54>key <01:45.90>to <01:46.25>my <01:46.66>heart <01:47.32>ooh<01:50.92>
[02:13.71]<02:13.71>You <02:13.94>could <02:14.09>be <02:14.22>the <02:14.37>one <02:14.56>that <02:14.73>I've <02:14.89>been <02:15.05>waiting <02:15.27>all <02:15.46>my <02:15.62>life <02:15.88>for<02:16.09>
[02:16.09]<02:16.09>You <02:16.38>could <02:16.56>be <02:16.73>the <02:16.94>key <02:17.11>to <02:17.28>lead <02:17.45>me <02:17.63>up <02:17.81>into <02:17.97>the <02:18.26>highest <02:18.81>floor<02:19.08>
[02:19.27]<02:19.27>Give <02:19.45>me <02:19.65>loving <02:19.91>keep <02:20.19>me <02:20.33>going <02:20.60>'til <02:20.82>the <02:20.99>midnight <02:21.58>hour<02:21.89>
[02:22.08]<02:22.08>Bring <02:22.24>me <02:22.30>up <02:22.52>lift <02:22.73>me <02:22.94>up <02:23.23>to <02:23.47>your <02:23.66>rainbow <02:24.23>tower<02:27.99>
[02:28.86]<02:28.86>Your <02:29.03>rainbow <02:29.63>tower<02:33.47>
[02:33.98]<02:33.98>My <02:34.28>Monday <02:34.89>doo-<02:35.13>oo-<02:35.50>doo<02:35.90>
[02:36.78]<02:36.78>Doo-<02:36.97>oo-<02:37.22>doo <02:37.63>doo-<02:37.83>oo-<02:38.11>doo<02:38.45>
[02:38.61]<02:38.61>Monday <02:38.86>my <02:39.13>my <02:39.49>Monday<02:40.24>
[02:44.68]<02:44.68>My <02:44.92>Monday<02:45.57>
[02:50.14]<02:50.14>My <02:50.31>Monday <02:50.86>doo-<02:51.23>oo-<02:51.47>doo<02:51.77>
[02:52.76]<02:52.76>Doo-<02:52.94>oo-<02:53.17>doo <02:53.57>doo-<02:53.99>oo-<02:54.16>doo<02:54.73>

    
"""
}
