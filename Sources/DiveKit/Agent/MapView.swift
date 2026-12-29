import Foundation

/// Google Maps and Google Earth say in the address of the page what they show, and open on what an address asks for. Holo gets
/// both: most of what is asked of a map then takes one step, and what it did can be read in numbers rather than guessed from a picture.
enum MapView {
    enum Site { case maps, earth, openStreetMap }

    static func site(_ url: URL?) -> Site? {
        guard let url, let host = url.host?.lowercased() else { return nil }
        if host == "earth.google.com" { return .earth }
        if host == "openstreetmap.org" || host == "www.openstreetmap.org" { return .openStreetMap }
        let google = host.range(of: #"^(www\.|maps\.)?google\.[a-z.]{2,6}$"#, options: .regularExpression) != nil
        return google && (url.path.hasPrefix("/maps") || host.hasPrefix("maps.")) ? .maps : nil
    }

    /// The address without what only the site can read (`/data=…`). Nil: it does not say what is shown.
    static func address(_ url: URL?) -> String? {
        guard site(url) != nil, let url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.query = nil
        parts.fragment = nil
        parts.percentEncodedPath = parts.percentEncodedPath.replacingOccurrences(of: #"/data=.*$"#, with: "", options: .regularExpression)
        guard parts.path.contains("/@"), let address = parts.string, address.count <= 400 else { return nil }
        return address
    }

    /// The other maps (OpenStreetMap, OpenTopoMap, trails, tracks) write zoom/latitude/longitude after the # of the address.
    static func centre(_ url: URL?) -> (zoom: String, latitude: String, longitude: String)? {
        guard let fragment = url?.fragment, ["http", "https"].contains(url?.scheme?.lowercased() ?? ""),
            let match = fragment.firstMatch(of: #/(?:^|map=)(\d{1,2}(?:\.\d+)?)/(-?\d{1,2}(?:\.\d+)?)/(-?\d{1,3}(?:\.\d+)?)(?:$|[/&])/#),
            let latitude = Double(match.2), let longitude = Double(match.3), abs(latitude) <= 90, abs(longitude) <= 180,
            match.2.contains(".") || match.3.contains(".")
        else { return nil }
        return (String(match.1), String(match.2), String(match.3))
    }

    /// Only the numbers: the rest of the address may hold a key.
    static func note(_ url: URL?) -> String? {
        if let view = address(url) { return "Full address of this page: \(view)" }
        guard let centre = centre(url) else { return nil }
        return
            "The map of this page is centred on latitude \(centre.latitude), longitude \(centre.longitude), at zoom \(centre.zoom): right after a search, the place found."
    }

    /// "Write down its latitude": the numbers then come with each screenshot, also on a map that is not known by its name.
    static func asksPosition(_ request: String) -> Bool {
        request.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .range(of: #"\b(latitude|longitude|coordinates|coordonnees|gps)\b"#, options: .regularExpression) != nil
    }

    /// Another view of the site in front: it takes the place of this one, not a new tab.
    static func replaces(_ open: URL?, with address: String) -> Bool {
        guard let site = site(open) else { return false }
        return site == self.site(Browser.url(address))
    }

    /// What the title of the window in front adds to a request such as "turn to the east".
    static func words(_ title: String?) -> String {
        let title = title?.lowercased() ?? ""
        return title.contains("google earth") ? " google earth" : title.contains("google maps") ? " google maps" : ""
    }

    /// `request`: normalized, between spaces.
    static func hints(_ request: String) -> [String] {
        func has(_ words: [String]) -> Bool { words.contains { request.contains($0) } }
        if has([" google earth ", " earth google "]) {
            let draws = has(HoloTools.outlineWords.filter { $0 != "google earth" } + [" shape", " draw "])
            let before = has([" histor", " timeline", " before ", " ago ", " avant ", " satellite image", " imagery"])
            return [earth] + (has([" pin ", " pins ", " placemark", " kml "]) ? [pins] : []) + (draws ? [shapes] : []) + (before ? [past] : [])
                + (has([" present", " slideshow", " fly over ", " flyover "]) ? [presentation] : [])
        }
        if has([" openstreetmap ", " open street map "]) { return [openStreetMap] }
        return has([" maps ", " map ", " street view ", " directions "]) && !has([" apple maps "]) ? [maps] : []
    }

    /// Holo put the Matterhorn 7 km away from memory.
    private static let numbers =
        "Do not trust your memory for latitudes and longitudes: search the place by its name first, then take them from the full address of the page."
    private static let maps = """
        Google Maps opens on what is asked with go_to_url. Fill in one of these, leave out what was not asked, write spaces as +. \
        Directions: https://www.google.com/maps/dir/?api=1&origin=A&destination=B&waypoints=C%7CD&travelmode=driving&avoid=tolls,highways \
        (travelmode is driving, walking, bicycling or transit; every place goes with its city and country, also the origin and the destination; a district is not found and leaves no route). \
        Places: https://www.google.com/maps/search/?api=1&query=bakery+near+Bastille+Paris. \
        A view: https://www.google.com/maps/@?api=1&map_action=map&center=LAT,LNG&zoom=12&basemap=satellite&layer=traffic \
        (LAT,LNG are numbers, never a name; basemap is roadmap, satellite or terrain; layer is traffic, transit or bicycling). \
        Street View: https://www.google.com/maps/@?api=1&map_action=pano&viewpoint=LAT,LNG&heading=90 \
        (viewpoint is where one stands, heading where one looks: 0 north, 90 east). \(numbers) For anything else, use the page.
        """
    private static let openStreetMap = """
        OpenStreetMap finds a place by its name with go_to_url: https://www.openstreetmap.org/search?query=Rifugio+Bonatti,+Courmayeur (spaces as +). \
        The map moves to it by itself, and the next screenshot comes with its latitude and longitude: take them from there, press nothing on the map.
        """
    private static let earth = """
        A tab of Google Earth already open on the place is used as it is: press that tab, search nothing. \
        Otherwise Google Earth opens on what is asked with go_to_url. A place found by its name, seen from above: https://earth.google.com/web/search/Mont+Blanc. \
        A view of your choice, best for a mountain or a monument, whose shape shows only from the side: \
        https://earth.google.com/web/@LAT,LNG,4700a,15000d,35y,90h,65t,0r, where LAT,LNG are latitude and longitude of the thing itself, never of the camera, \
        a: height of the ground there in meters, d: meters from the camera to it (a monument 800, a mountain 15000, a city 20000, an island 300000), \
        h: where the camera looks (0 north, 90 east, 180 south, 270 west: to look east is 90h, but to see something from the east is to look west, 270h), \
        t: 0 looks straight down, 65 looks from the side. To turn, tilt, move closer or further, take the full address of the page and change only those numbers (closer: a third of d). \
        \(numbers) \
        It takes about 5 seconds to show: wait. If a window about news is in the way, close it. \
        If a search shows several pins or a whole region, search again with the full name in English and the country. \
        A region or a long valley has its middle anywhere: search a viewpoint or a peak in it instead.
        """
    private static let shapes = """
        To draw a shape on Google Earth: look straight down (0t), with the whole area clear of the right third of the page, where a panel opens \
        while you draw. Then call trace_area once on the area, and press nothing before: it turns the drawing tool on, finds the edge, \
        clicks every corner and closes the shape. Thin dashed white lines on the map are borders, not your drawing. \
        The panel then gives its area in km². Press Save to project (the first time, choose Local KML file). \
        The name is then selected in the panel: write the name and submit. Its colors are under Edit: Fill (color, then opacity: 50% shows well) and Outline; \
        then press Done. The map is only in this tab until you press Save as at the top: keep .kml at the end of the file's name. \
        The title at the top left stays Untitled KML file, also once saved under another name: leave it. \
        A shape that went wrong: close its panel with the cross before it is saved, and start again. \
        Once something is drawn, never go to an address in this tab, which would lose it: move with the search field and the page's own buttons. \
        To see it from the side, press the 3D button at the bottom right once: the view tilts and turns around it by itself.
        """
    private static let past = """
        How a place looked before, on Google Earth: press the clock with an arrow around it in the toolbar. A bar with a line of years opens over the map: \
        press a dot of the line, left of the year in question, or the small arrows around the date, and wait until the bottom of the page says 100% before you look. \
        The cross at the right end of that bar brings back the pictures of today; close it before you draw.
        """
    private static let presentation = """
        To present a map on Google Earth, full screen and without the tools: press the play icon left of Add to map project; the arrows at the bottom left \
        go from one place to the next, the arrow at the top left ends it. What each place shows is set under its Edit, More settings: \
        turn and tilt the map first (3D button), then press Capture this view.
        """
    private static let pins = """
        To make a map with pins on Google Earth without an account: open the first place with its search address, press Save to project in its card, \
        choose Local KML file, then Done. Find each next place with the search field of the page, top left (dismiss what covers it), never with an address, \
        which would lose the names of the pins, and press Save to project again. Without a card, press the pin in the toolbar, click the place, \
        and write its name. At the end, check in the list on the left that each place is there with its name. \
        Save the file on the Mac only if the user asks for it.
        """
}
