import Foundation

/// Strings people type on purpose that no word list of written English holds. Autocorrect tries to
/// make a word of every string it does not know, so these are named.
enum ChatWords {
    private static let known: Set<String> = Set(
        """
        idk idc idek ikr imo imho tbh ngl fr frfr smh lol lmao lmfao rofl omg omfg wtf wth btw brb brt gtg g2g ttyl
        tysm tyvm ty thx thnx tnx pls plz plss nvm abt bc cuz coz tho thru rn atm asap fyi afaik iirc irl iykyk
        jk tmr tmrw tmrow tdy ystd wbu hbu hmu wyd wya omw otw ofc obv obvs prob probs def defs deffo sus rizz yeet
        bruh bro bros bestie delulu goat goated lowkey highkey vibe vibes slay cringe simp stan drip bussin
        yaay yay yayy okayy okk okie okiee heyy hii hiii hehe hehee haha hahaha hmm hmmm umm uhh ooh ooo oof ugh meh
        nah nahh yeahh yess yesss noo nooo soo sooo gonna wanna gotta dunno kinda sorta lemme gimme gotcha
        yo yoo yea yeap yup yep nope okey aight tho lit mid cap nocap based dope hella legit fam sis bestie ick
        uni unis sem sems prof profs airpod airpods boba matcha naan ramen kimchi tteokbokki
        dm dms pfp fomo yolo tldr eta poc pr prs repo repos api apis ui ux mvp sql css html json yaml npm xcode
        backend frontend fullstack localhost env envs cron params param args arg config configs regex async await sync
        bool enum struct init stdin stdout stderr sudo ssh url urls uri http https dns cdn cli sdk ide llm llms
        gpt gpu gpus cpu cpus ram ssd usb wifi app apps auth oauth jwt webhook webhooks middleware changelog readme
        codebase monorepo devops ci cd pwa seo saas figma vercel github gitlab docker kubernetes postgres sqlite redis
        tv tvs ai ml mp dr mr mrs ms vs ny la uk eu usa ad ads ceo cto phd nus ntu
        supabase firebase linux ubuntu macos ios ipados swiftui uikit typescript javascript python nextjs nodejs
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// The log10 frequency a word needs to be what a tripled letter meant: "egg" and "kiss" have it,
    /// "goo", "shh" and "byee" do not.
    static let commonFloor: Float = -4.8

    /// Whether `word` (folded) is one of them, or is drawn out for effect: a letter four times or more
    /// in a row, or three times where twice makes no common word ("yesss", "byeee"). Three letters where one has two
    /// ("neeed", "alll") are a key that landed once too often.
    static func isDeliberate(_ word: String, isCommon: (String) -> Bool = { _ in false }) -> Bool {
        if known.contains(word) { return true }
        let letters = Array(word)
        var tripled: [Int] = []
        var run = 0
        for index in letters.indices {
            run = index > 0 && letters[index] == letters[index - 1] ? run + 1 : 1
            if run == 3 { tripled.append(index) }
            if run > 3 { return true }
        }
        guard let index = tripled.first else { return false }
        if tripled.count > 1 { return true }
        var once = letters
        once.remove(at: index)
        // The list holds "aa", "shh", "goo" and "byee" too.
        return once.count < 3 || !isCommon(String(once))
    }
}
