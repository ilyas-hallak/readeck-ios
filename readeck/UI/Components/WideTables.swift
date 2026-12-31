/// Lets tables that don't fit into the article scroll sideways, all others stay as they are.
/// Only sets a class: an extra container around the table would shift the paths highlights
/// are stored with.
enum WideTables {
    static let css = "table.reader-wide-table { display: block; overflow-x: auto; }"

    static let script = """
    (function() {
        function markWideTables() {
            document.querySelectorAll('table').forEach(table => {
                table.classList.remove('reader-wide-table');
                const parent = table.parentElement;
                const style = getComputedStyle(parent);
                const available = parent.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight);
                table.classList.toggle('reader-wide-table', table.offsetWidth > available + 1);
            });
        }
        markWideTables();
        window.addEventListener('load', markWideTables);
        window.addEventListener('resize', markWideTables);
    })();
    """
}
