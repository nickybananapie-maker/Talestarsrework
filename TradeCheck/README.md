# TradeCheck

An iPhone and iPad app that connects to your Kalshi account, looks at every open
position and resting order (including ones your bot placed), and tells you which
look good, which look bad, and why. You can sell or cancel the bad ones from the app.

It isn't made by Kalshi and it isn't financial advice.

## Install it

The app isn't in the App Store, so it has to be signed with your own Apple ID.

- **Without a Mac project:** open the latest "TradeCheck" run under this repo's
  Actions tab, download `TradeCheck-ipa`, unzip it, and install `TradeCheck.ipa`
  with AltStore or Sideloadly.
- **With a Mac:** `brew install xcodegen`, run `xcodegen generate` in this folder,
  open `TradeCheck.xcodeproj`, choose your team under Signing, and press Run.

With a free Apple ID, apps stop opening after 7 days until you install them again.

## Connect it

1. Open your [Kalshi profile settings](https://kalshi.com/account/profile) and find **API Keys**.
2. Create a key. Read access is enough to see verdicts. Add trading access only
   if you want to remove trades from the app.
3. Keep the key file it downloads and copy the key ID, then enter both in the app.
   Kalshi shows them only once. Either key type works.

The key is stored in the device's Keychain. Never put it in this repo, which is public.

## How it decides

One serious problem makes a trade **Bad**. Any warning makes it **Check**. **Good**
needs evidence for the trade, and with neither you get **No red flags**.

| It looks at | Bad | Check | Good |
| --- | --- | --- | --- |
| Your number for the chance, against the price after fees | Selling, or not buying, is better | | Worth it by 3 points or more |
| Market's chance since you bought | Down 15¢, or halved | Down 5¢ | Up 5¢ |
| Your settled bets in the same series | Losing over 20 events or more | Leaning bad over 10 or more | Winning or leaning good |
| Your settled bets at a similar price | | Clearly losing | |
| Share of your account | Over twice your limit | Over your limit (10%), for one trade or one event | |
| Getting out | | No buyers, or a gap of 6¢ or more | |
| Payoff | | 95¢ or more with a week or longer to go, or a new order at 95¢ and up | |
| Orders | | Under 10¢, 10¢ below the best bid, or open 2 days with no end date | |

If your own number backs a trade, most of the other warnings about it are softened.
The 15¢, 10% and 6¢ limits can be changed in Settings.

The under-10¢ warning comes from [Makers and Takers: The Economics of the Kalshi
Prediction Market](https://mpra.ub.uni-muenchen.de/126350/) (Bürgi, Deng and Whelan).

It can't see your bot's reasons for a trade, and fees shown are estimates.

## Layout

- `Kit/` has the Kalshi client and the rules, with tests. `swift test --package-path Kit` runs them.
- `App/` has the screens.
- `project.yml` generates the Xcode project.
